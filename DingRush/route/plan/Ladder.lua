-- Plan, part 4/5 (#795): Plan.Ladder (split from Repair.lua), the rungs D3 and D4 in the plan's coroutine; "Planning...";
-- #800: a stay passed by level taken up again in its zone (Plan.BackHere); the new stay's line (Plan.AnnounceStay).
local _, DR = ...
local NO_LIST = {} -- (read in place of a nil list)
local Plan = DR.Plan
local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local format, ipairs, pairs, type, tonumber, tostring = string.format, ipairs, pairs, type, tonumber, tostring
-- the earlier parts' locals (Plan._)
local K, levelNow, cur, rt, arith, leave = Plan._.K, Plan._.levelNow, Plan._.cur, Plan._.rt, Plan._.arith, Plan._.leave
local impossible, addRec, inFight = Plan._.impossible, Plan._.addRec, Plan._.inFight
local repairRec, goalSig, zoneName = Plan.RepairRec, Plan.GoalSig, Plan.ZoneName

-- A route's plan (no numbers) is not repaired; its pins apply as far as they can without numbers: "never" and "this zone
-- next" ("smaller" and "larger" need the Atlas's numbers). -> {never, next} done, or nil
local function routePins(p, pins, level)
  local c = p.cur
  if not c then return nil end
  local done = {}
  for i = c, #p.stays do
    local s = p.stays[i]
    if not s.done and pins.never[s.map] then leave(p, i, "pin", false); done.never = true end
  end
  if pins.next then
    local k, first
    for i = c, #p.stays do
      if not p.stays[i].done then
        first = first or i
        if p.stays[i].map == pins.next then k = i break end
      end
    end
    if k and first and k ~= first then
      local s = table.remove(p.stays, k)
      table.insert(p.stays, first, s)
      for i, x in ipairs(p.stays) do x.id = i end
    end
    if k then done.next = true end
  end
  if not next(done) then return nil end
  local PP = DR.PlanPage
  for _, w in ipairs(PP and PP.Pins and PP.Pins(p) or NO_LIST) do
    if w.kind == "next" and done.next and not w.applied then w.applied = floor(tonumber(p.played) or 0) end
  end
  for k in pairs({ hold = 1, holdFor = 1, qs = 1, qsFor = 1, tailFor = 1 }) do rt[k] = nil end
  p.cur = nil
  Plan.Sync(p, nil, level, true)
  return done
end

local function say(msg) if DR.Print then DR.Print(msg) end end
-- new #182: what the last repair said of each pin it did not apply ("not applied: your chosen stay"), for the page
local function pinNotes(p, applied)
  local PP = DR.PlanPage
  for _, w in ipairs(PP and PP.Pins and PP.Pins(p) or NO_LIST) do
    if type(w) == "table" and not w.applied and w.kind ~= "never" then
      local v = applied and applied[w.kind]
      w.note = type(v) == "string" and v or nil
    end
  end
end
local function fmtHM(sec)
  sec = abs(tonumber(sec) or 0)
  local h, mm = floor(sec / 3600), floor(sec % 3600 / 60 + 0.5)
  if h > 0 then return format("%d h %02d m", h, mm) end
  return format("%d min", mm)
end

-- #795: "Planning..." on the window while a repair or a rebuild runs: Plan.SetBusy(what), SetBusy(nil) when done.
local running, coStatus = coroutine.running, coroutine.status
function Plan.SetBusy(what)
  if not what then rt.busy = nil return end
  local co, main = running()
  rt.busy = { what = what, co = (not main) and co or nil }
end
-- -> what is being planned, or nil (also once its coroutine died or the live router dropped it)
function Plan.Busy()
  local b = rt.busy
  if not b then return nil end
  local live = DR.Replan and DR.Replan.live
  if b.co and (coStatus(b.co) == "dead" or (live and live.co ~= b.co)) then rt.busy = nil return nil end
  return b.what
end

-- #795: a pin in words ("Un'Goro Crater next", "never Tanaris") and the pins a D4 repair is about (in force)
local function wishText(w)
  local z = w.zone or zoneName(w.map)
  return w.kind == "never" and ("never " .. z) or (z .. " " .. tostring(w.kind))
end
Plan.WishText = wishText
local function wishes(p)
  local out, PP = {}, DR.PlanPage
  for _, w in ipairs(PP and PP.Pins and PP.Pins(p) or NO_LIST) do
    if type(w) == "table" and w.map ~= nil and (w.kind == "never" or not w.applied) then out[#out + 1] = w end
  end
  return out
end
-- #795: after a D4 repair for your pins: the ones it applied (words), and a chat line for each it could not. kept: the
-- plan already does what an applied one asks (marked applied, not asked again).
local function wishResult(p, list, applied, kept)
  local done = {}
  for _, w in ipairs(list) do
    if kept and w.kind ~= "never" and applied and applied[w.kind] == true then w.applied = floor(tonumber(p.played) or 0) end
    if w.kind == "never" or w.applied then done[#done + 1] = wishText(w)
    else say(format("pin: %s not applied: %s", wishText(w), tostring(w.note or "the repaired plan does not take it"))) end
  end
  return table.concat(done, ", ")
end

-- The words of an adoption (D3) or of a new plan (D4) -> the line.
local function adoptLine(p, rung, info, what)
  local c = cur(p)
  local e = p.eta or {}
  local pace = tonumber(e.pace) or Plan.Pace(p)
  if rung == 4 then
    local d = (info.gain or 0) * pace
    return format("New plan: %s, 60 comes ~%s %s.", what or "your goals changed", fmtHM(d), d >= 0 and "sooner" or "later")
  end
  local h = (tonumber(e.sec) or 0) * pace / 3600
  local late = ((info.drift0 or 0) - (info.gain or 0) * pace) / 60
  return format("Re-routed from here: %s next. 60 in ~%s h (%s%d min).", c and zoneName(c.map) or "?", Plan.Hours(h),
    late >= 0 and "+" or "-", floor(abs(late) + 0.5))
end
Plan.AdoptLine = adoptLine

-- Plan.Ladder(p, pause, level): the rungs D3 and D4, in the plan's coroutine. -> rung (3, 4 or nil), the line said
function Plan.Ladder(p, pause, level)
  if not p then return nil end
  level = level or levelNow()
  -- new #88: the tools' paybacks, once a plan build and a level (cached), a re-time a slice
  if K.tools then Plan.Tools(p, level, pause) end
  local R = repairRec(p)
  local played = tonumber(p.played) or 0
  local sig, pinSig, party = goalSig(p)
  -- #795: a new plan (a rebuild) starts from no pins applied, so D4 applies the pins in force
  if R.sig == nil then R.sig = "|" .. (sig:match("|([^|]*)$") or "1") end
  -- new #130: a signature saved before the settled party keyed a party of 3 to 5 by its size: it is a party (2) now
  if type(R.sig) == "string" then R.sig = R.sig:gsub("|([3-5])$", "|2") end
  local pins, _, anyPin = Plan.PinSet(p)
  local why4
  if R.sig ~= sig then
    local oldPins, oldParty = tostring(R.sig):match("^(.-)|(.*)$")
    local newParty = tostring(sig):match("|([^|]*)$")
    if oldPins ~= pinSig then why4 = "pins"
    elseif tostring(oldParty) ~= tostring(newParty) then why4 = newParty ~= "1" and "group" or "solo" end
  end
  local why3 = Plan.OffPlan(p, level)
  local imp = impossible(p, level, pins)
  R.rung = (why4 and 4) or (why3 and 3) or nil
  R.why = (why4 == "pins" and "your wishes changed") or (why4 == "group" and "a group formed")
    or (why4 == "solo" and "the group left") or why3
  -- the deviation's clock: open at D3 or D4, closed by an adoption or once you are off D3 under K.driftD1 of drift
  if R.rung and not R.dev then
    R.dev = { at = played, why = R.why }
  elseif R.dev and not R.rung and Plan.DriftOf(p, level) < K.driftD1 then
    addRec(R, (played - (tonumber(R.dev.at) or played)) / 60)
    R.dev, R.step, R.next = nil, 0, nil
  end
  if inFight() then
    if Plan.SwapHeld then Plan.SwapHeld(p) end -- (new #182: a pending swap asks for a re-plan after the fight)
    return R.rung
  end
  -- new #182: your zone swap from its priced re-flow, before the rungs act on the plan (which then holds it in place)
  local said = Plan.SwapStep and Plan.SwapStep(p, pause, level) or nil
  if said then why3, imp = Plan.OffPlan(p, level), impossible(p, level, pins) end
  -- #185 (D4): the mount funded by your helpers' gold: the plan is re-timed with it (Plan.Tools) and says what it saves
  local mt = K.tools and type(p.tools) == "table" and p.tools.list and p.tools.list.mount
  if type(mt) == "table" then
    local nowF = mt.fund and mt.fund.helped and true or false
    if R.funded == nil then R.funded = nowF
    elseif nowF ~= R.funded then
      R.funded = nowF
      if nowF then
        said = format("New plan: with the mount funded, 60 comes ~%s sooner.", fmtHM(mt.fund.save))
        say(said)
        Plan.Log("adopt", said, p)
      end
    end
  end
  -- D4 from your wishes on a route's plan: what can be applied without numbers
  if why4 == "pins" and not arith(p) then
    R.sig = sig
    local done = routePins(p, pins, level)
    R.sig = goalSig(p)
    if pins.next and not (done and done.next) then
      say(format("pin: %s next not applied: no stay of the zone ahead", zoneName(pins.next)))
    end
    if done then
      said = format("New plan: your wishes applied (%s); a route's plan has no numbers to price them.",
        (done.next and done.never and "this zone next, never this zone") or (done.next and "this zone next")
          or "never this zone")
      say(said)
      Plan.Log("adopt", said, p)
    end
    return R.rung, said
  end
  -- new #159: far off the plan: repaired from here once a cause, K.repair on or off; adopted by the switching rule
  local farWhy
  local fk, fx, fw = Plan.FarDue(p, level)
  if fk then
    R.far = type(R.far) == "table" and R.far or {}
    R.far[fk], R.farAt = { stay = p.cur, adopt = tonumber(R.adopt) or 0 }, played
    farWhy = fk == "lv" and format("far off the plan: level %.2f in stay %d, which it has at %.2f", level, p.cur, fw)
      or format("far off the plan: %d min behind its schedule", floor(fx / 60 + 0.5))
    if not arith(p) then Plan.Log("repair", farWhy .. "; a route's plan has no numbers to re-route with", p) end
  end
  local cause = farWhy or R.why or imp
  local due = (why4 == "pins") or farWhy ~= nil or (K.repair and (why4 or imp or (why3 and played >= (tonumber(R.next)
    or -1) and played - (tonumber(R.adoptAt) or -1e9) >= K.coolDown)))
  if due and arith(p) then
    local list = why4 == "pins" and wishes(p) or NO_LIST
    Plan.SetBusy(why4 == "pins" and "your wishes" or "a repair")
    local r, whyNot = Plan.Repair(p, pause, { pins = pins, level = level })
    Plan.SetBusy(nil)
    if r then pinNotes(p, r.applied) end
    R.n = (tonumber(R.n) or 0) + 1
    R.sig = sig
    if r then
      -- #795: forced only when the repair applied a pin (one it could not apply does not force another plan)
      local took = false
      for _, v in pairs(r.applied or NO_LIST) do if v == true then took = true end end
      local force = (why4 == "pins" and anyPin and took and "pins") or (K.repair and imp and "impossible") or nil
      local ok, info = Plan.Adopt(p, r, cause, force)
      if ok then
        Plan.Sync(p, nil, level, true)
        local wd = why4 == "pins" and wishResult(p, list, r.applied, false) or ""
        local what = (wd ~= "" and ("with your wishes (" .. wd .. ")"))
          or (why4 == "group" and format("priced for your group of %d", party or 2))
          or (why4 == "solo" and "priced solo again") or nil
        said = adoptLine(p, why4 and 4 or 3, info, what)
        say(said)
        Plan.Log("adopt", format("%s (gain %d s, margin %d s, %d of %d draws%s; %s)", said, info.gain, info.margin,
          info.wins, info.of, info.forced and (", " .. info.forced) or "", tostring(cause)), p)
        if R.dev then addRec(R, (played - (tonumber(R.dev.at) or played)) / 60) end
        R.dev, R.rung = nil, nil
        R.sig = goalSig(p) -- (the pins applied once are out of it now)
        Plan.Tail(p, pause)
      else
        Plan.Log("repair", format("repair: the plan in hand kept (gain %d s against a margin of %d s, %d of %d draws; %s)",
          info.gain, info.margin, info.wins, info.of, tostring(cause)), p)
        R.step = min((tonumber(R.step) or 0) + 1, 8)
        R.next = played + min(K.backoffMax, K.backoff * 2 ^ (R.step - 1))
        if #list > 0 then -- #795: your wishes are said either way
          local wd = wishResult(p, list, r.applied, true)
          R.sig = goalSig(p)
          if wd ~= "" then said = format("Plan kept: it already has your wishes (%s).", wd); say(said) end
        end
      end
    else
      Plan.Log("repair", "repair: " .. tostring(whyNot), p)
      if #list > 0 then say(format("pin: your wishes not applied: %s", tostring(whyNot))) end
      R.next = played + K.backoffMax
    end
  elseif why4 then
    R.sig = sig
  end
  -- the pins' costs: after a change of the plan, a new stay, or an hour of play
  if arith(p) and not inFight() then
    local key = tostring(p.cur) .. ":" .. tostring(#p.stays)
    if p.costs == nil or rt.costsFor ~= p or rt.costsKey ~= key or played - (tonumber(rt.costsAt) or -1e9) >= 3600 then
      rt.costsFor, rt.costsKey, rt.costsAt = p, key, played
      Plan.PinCosts(p, pause, level)
    end
  end
  return R.rung, said
end


-- #800 (K.backStay): coming back is free. A stay left by level stays open to its stages' last level + PlanSearch.K.late
-- (a route plan: its leave). -> that level
function Plan.BackTop(p, i, s)
  local PS = DR.PlanSearch
  local hi = tonumber(s.leave) or 60
  if arith(p) and PS and PS.RetimeMeta then
    for _, a in ipairs(PS.RetimeMeta(p.atlas).list or NO_LIST) do
      if tonumber(a.st) == i and a.k == "stage" then hi = math.max(hi, tonumber(a.hi) or hi) end
    end
  end
  return hi + (PS and PS.K and tonumber(PS.K.late) or 1)
end
-- Stay s's planned hand-ins still open at level -> their count, their XP now (Nav's value).
function Plan.BackLeft(s, level, isDone)
  local N = DR.Nav
  local n, xp = 0, 0
  for _, q in ipairs(s.handins or NO_LIST) do
    if Plan.HandinOpen(q, level, isDone, s) then
      n = n + 1
      xp = xp + (N and N.QuestValueXP and tonumber(N:QuestValueXP(q)) or 0)
    end
  end
  return n, xp
end
-- The stay passed by level to take up again: of the zone you stand in (not current stay c's), open at level, its open
-- hand-ins' XP x the bid (Plan.XPSec) over their seconds (its price x their share). -> index, xp, sec, or nil
function Plan.BackHere(p, c, level, isDone)
  local okI, inside = pcall(IsInInstance or function() return false end)
  if okI and DR.Plain then inside = DR.Plain(inside) end -- (#806: no DR.Plain in tools/plan_run.lua)
  if not K.backStay or (okI and inside) then return nil end
  local m = DR.Pos and (DR.PlanPos or DR.Pos)()
  local cs = c and p.stays[c]
  if not m or (cs and cs.map == m) then return nil end
  for i = (c or #p.stays + 1) - 1, 1, -1 do
    local s = p.stays[i]
    if s.done and s.backTop and s.map == m and level <= s.backTop then
      local n, xp = Plan.BackLeft(s, level, isDone)
      if n > 0 and xp > 0 then
        local T = Plan.Price(s, level, p.class)
        if T <= 0 then T = tonumber(s.sec) or 0 end
        local sec = T * n / math.max(1, #(s.handins or NO_LIST))
        if xp * (tonumber((Plan.XPSec(level, p))) or 0) > sec then return i, xp, sec end
      end
    end
  end
  return nil
end

-- new #115: a stay's line, "Stranglethorn Vale, until level 38, about 4 h" (Plan.StayEnd's level; the time left by the
-- arrival's re-time). #1121: a stay taken up again (#800) ends with its open hand-ins: "..., 6 quests left, about 1.2 h".
-- -> the line, its zone, the rest of it, the open hand-ins of a stay taken up again (else nil)
function Plan.StayText(p, i, isDone)
  local s = p and p.stays and p.stays[i]
  if not s then return nil end
  local e = type(p.eta) == "table" and p.eta or {}
  local pace = tonumber(e.pace) or Plan.Pace(p)
  local sec = type(e.left) == "table" and tonumber(e.left[i]) or tonumber(s.sec)
  local when = ""
  if sec then
    local m = sec * pace / 60
    when = m < 60 and format(", about %d min", max(1, floor(m / 5 + 0.5) * 5))
      or format(", about %s h", (Plan.Hours(m / 60):gsub("%.0$", "")))
  end
  local left = s.backAt and not s.done and Plan.BackLeft(s, levelNow(), isDone) or 0
  local upto = Plan.StayEnd(p, i, levelNow())
  local zone = DR.ZoneName(s.map)
  local rest = (left > 0 and format("%d quest%s left", left, left == 1 and "" or "s")
    or ("until level " .. (upto and DR.Lv(upto) or "?"))) .. when
  return zone .. ", " .. rest, zone, rest, left > 0 and left or nil
end
-- The stay text said a moment ago (within 60 s) and not yet taken: the route notice of the plan made for the new stay
-- is that text with what comes next, and says nothing more in chat.
function Plan.TakeStayNote()
  local n = rt.stayNote
  if n and GetTime and GetTime() - n.t <= 60 then
    rt.stayNote = nil
    return n.text
  end
  return nil
end
-- new #115: the new stay, said once: "New zone: Stranglethorn Vale, until level 38, about 4 h." ("Next stay:" in the
-- same zone; #1121: "Back in Un'Goro Crater: 6 quests left, about 1 h." for one taken up again): the route notice (the
-- tip row, click hides it) and one chat line. Nothing for the first plan, a load or a quiet look.
function Plan.AnnounceStay(p, i, old, quiet)
  if quiet or not old or not p.stays[i] then return end
  if rt.announced == p and rt.announcedAt == i then return end
  rt.announced, rt.announcedAt = p, i
  local body, zone, rest, left = Plan.StayText(p, i)
  if not body then return end
  local was = p.stays[old]
  local lead = (was and was.map == p.stays[i].map) and "Next stay: " or "New zone: "
  local text = left and format("Back in %s: %s.", zone, rest) or (lead .. body .. ".")
  rt.stayNote = { text = text, t = GetTime and GetTime() or 0 } -- (the plan's install that follows carries it: Plan.TakeStayNote)
  local R = DR.Replan
  if R and GetTime then
    local till = "level " .. (body:match("until level ([%d%.]+)") or "?")
    if left then till = left == 1 and "its last quest is handed in" or format("its %d quests are handed in", left) end
    R.notice = { text = text, t = GetTime(), tip = { { title = left and "Back for the quests left" or "The plan's next stay" },
      { "Where", zone }, { "Until", till },
      left and "You out-levelled this stay; its quests still pay for their time." or "The plan moves on there by itself." } }
  end
  if DR.Print then DR.Print(text) end
end
