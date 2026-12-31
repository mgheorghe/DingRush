-- UI, part 2b (#153): the errand arrow, the how and tip rows, the XP card's values.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
local EM = UI._.EM
local INNER, DOT, EN, TIP_ROTATE = UI._.INNER, UI._.DOT, UI._.EN, UI._.TIP_ROTATE
local settings, label = UI._.settings, UI._.label
local fmtK, npcName = UI._.fmtK, UI._.npcName
-- The arrow's target when it's an errand rather than the step: Live's town stop, a gathering
-- node, a Here pick, or a hunt for another quest (the step's own hunt is the step). nil otherwise.
function UI.Errand(Nav, s)
  local t = Nav and Nav.arrow
  if not (type(t) == "table" and t.live and t.map and t.x and t.y) then return nil end
  -- the step's own hunt is the step; the radar's (#88: "Find: X", "Seen: X") is shown as an errand
  local radar = type(t.wkey) == "string" and t.wkey:find("radar:", 1, true) ~= nil
  if t.kind == "hunt" and not radar and s and (s.type == "COMPLETE" or s.type == "GRIND") and (t.q == nil or t.q == s.q) then
    return nil
  end
  if t.kind == "escort" and s and t.q == s.q then return nil end -- #136: the step's own escort (live/Escort.lua)
  return t
end

-- #156: the radar's sighting when the errand is its "Seen:" one (key "radar:<key>", not the "Find:" hunt's
-- "hunt:radar:..."), and the skull button is on: {name = ...} for UI:ApplyRadarSkull. nil otherwise.
function UI.RadarSkullFor(errand)
  local R = DR.Live and DR.Live.Radar
  if not (R and R.SkullFor and type(errand) == "table" and type(errand.wkey) == "string") then return nil end
  if errand.wkey:sub(1, 6) ~= "radar:" then return nil end
  local f = R:SkullFor()
  if not (f and errand.wkey == "radar:" .. tostring(f.key)) then return nil end
  return { name = f.name }
end

-- #90: the "how" tip of the quest you're on: the COMPLETE step's own (step.tip, tipKind, tipItem, tipNpc), else
-- route.howTips[q]; "{bags}" becomes " (bags)" while the item is in your bags. Returns {text, plain, kind, item, npc, at,
-- q, tips} or nil. A quest 3+ levels above you (#131) takes the how row with its why (step.why); a "use" tip keeps its row.
function UI.HowTip(Nav, s, errand)
  if type(errand) ~= "table" then errand = nil end
  if type(s) ~= "table" then s = nil end
  -- new #29: a made item's chain: "None in bags, bank or alts · or buy 1 Silver Bar at the auction house"
  local C = DR.Chain
  local okC, ch = pcall(function() return C and C.HowTip and C:HowTip(Nav, s, errand) end)
  if not okC then DR:Error("ui chain how", ch) elseif type(ch) == "table" then return ch end
  local how = UI.HowOnly(Nav, s, errand)
  local why = (not errand) and s and (s.type == "ACCEPT" or s.type == "COMPLETE") and type(s.why) == "string"
    and s.why ~= "" and s.why or nil
  if not why then return how end
  if how and how.kind == "use" then
    table.insert(how.tips, 2, "Why: " .. why)
    return how
  end
  local qname = s.name or (Nav and Nav.QuestName and s.q and Nav.QuestName(s.q)) or nil
  local lines = { { title = "Why: " .. tostring(qname or "this quest") }, why }
  for k, l in ipairs(how and how.tips or {}) do
    if k > 1 then lines[#lines + 1] = l end
  end
  return { text = "Why: " .. why, plain = why, kind = "why", q = tonumber(s.q), count = 0, tips = lines }
end

-- The how tip alone (UI.HowTip adds the why).
function UI.HowOnly(Nav, s, errand)
  if type(errand) ~= "table" then errand = nil end
  if type(s) ~= "table" then s = nil end
  local q
  if errand then q = errand.q elseif s and s.type == "COMPLETE" then q = s.q end
  q = tonumber(q)
  if not q then return nil end
  local src
  if s and s.q == q and s.type == "COMPLETE" and type(s.tip) == "string" and s.tip ~= "" then
    src = { tip = s.tip, tips = s.tips, kind = s.tipKind, item = s.tipItem, npc = s.tipNpc }
  else
    local r = Nav and Nav.route
    local h = r and type(r.howTips) == "table" and r.howTips[q]
    if type(h) == "table" and type(h.tip) == "string" and h.tip ~= "" then src = h end
  end
  -- #110: a target in a cave you aren't in yet: go in by the entrance (a hand-written override wins)
  local okC, cv = pcall(function() return DR.Caves and DR.Caves:Tip(Nav, s, q) end)
  if not okC then DR:Error("ui caves tip", cv) end
  if okC and type(cv) == "table" and not (src and src.kind == "override") then
    local cname = (s and s.q == q and s.name) or (Nav and Nav.QuestName and Nav.QuestName(q)) or nil
    local clines = { { title = "How: " .. tostring(cname or "this quest") } }
    for _, l in ipairs(cv.tips) do clines[#clines + 1] = l end
    for _, l in ipairs(src and type(src.tips) == "table" and src.tips or {}) do
      if type(l) == "string" and l ~= "" then clines[#clines + 1] = (l:gsub("{bags}", "")) end
    end
    return { text = "Tip: " .. cv.plain, plain = cv.plain, kind = "cave", q = q, count = 0, tips = clines }
  end
  if not src then return nil end
  local item = tonumber(src.item)
  local count = item and (DR.Num(C_Item and C_Item.GetItemCount, item) or DR.Num(_G.GetItemCount, item)) or 0
  local raw = tostring(src.tip)
  local cut = raw:find("{bags}", 1, true)
  local at = cut and raw:sub(cut + 6):gsub("^%s+", "") or nil
  local plain = raw:gsub("{bags}", count > 0 and " (bags)" or "")
  local qname = (s and s.q == q and s.name) or (Nav and Nav.QuestName and Nav.QuestName(q)) or nil
  local lines = { { title = "How: " .. tostring(qname or "this quest") } }
  for _, l in ipairs(type(src.tips) == "table" and src.tips or { raw }) do
    if type(l) == "string" and l ~= "" then lines[#lines + 1] = (l:gsub("{bags}", "")) end
  end
  if item and count == 0 and src.kind == "use" then lines[#lines + 1] = "The item isn't in your bags right now" end
  -- #88: the radar watches named targets; say so for a single spawn, a patrol or a scattered one
  local npc = tonumber(src.npc)
  local R = DR.Live and DR.Live.Radar
  if npc and (src.kind == "single" or src.kind == "patrol" or src.kind == "many") then
    if R and type(R.watch) == "table" and R.watch[npc] then
      lines[#lines + 1] = "The radar watches for it: a sound, a chat line and the arrow when it's in view"
    else
      local nm = npcName(npc)
      if nm then lines[#lines + 1] = "/dr radar add " .. nm .. ": an alert when it's in view" end
    end
  end
  return { text = "Tip: " .. plain, plain = plain, kind = src.kind, item = item, npc = npc, at = at, q = q,
    count = count, tips = lines }
end

-- The tip row, one line: urgent upkeep first, the rotation last. An offer blocked with the X or put off with next is
-- not shown (the Recorder's memory, /dr advice reset). UI.offerKey: the offer the last tipText call returned.
local function refusedKey(key) return DR.AdviceRefused and DR.AdviceRefused(key) end
local function setOffer(key, kind) UI.offerKey, UI.offerKind = key, kind end
local function gearKey(g)
  local id = tonumber(tostring(g.link or ""):match("item:(%d+)")) or tonumber(g.itemID)
  return "gear:" .. tostring(id or g.name)
end

-- new #115: the GEAR tile is on screen and open (its next-boss band names the boss)
function UI.GearTileShown()
  local t = UI.dungeonTile
  return t ~= nil and t.IsShown ~= nil and t:IsShown() and not settings().dungeonCardFolded
end

-- #1009: the gear goals' first build (6 to 10 client-ms a rebuild, far more with the GearQuest index cold) in Craft.JOBS,
-- not inside the tip row: no gear tips until it is done (Gear.lastGoals moves the window's signature)
local function gearTips()
  local G = DR.Gear
  if not G then return nil end
  local J = DR.Craft and DR.Craft.JOBS
  if not (G.cache or G.lastGoals) and J and J.On() and not J.Inside() and G.GoalsJob then
    if not J.byKey["gear goals"] then J.Add("gear goals", G.GoalsJob, { G, n = 1 }) end
    return nil
  end
  return G:Tips()
end
-- Live hints and route tips, rotating every TIP_ROTATE s: text, colour, isAnswer. how: a quest tip that couldn't have
-- the next row.
local function tipText(Nav, urgent, liveRest, hearth, extra, how)
  UI.offerKey, UI.offerKind, UI.tipRotates = nil, nil, false
  local O = DR.Only
  if O and O.Active() then -- #839: /dr only: no offer, advice or rotation; how to do the step, else the list
    if Nav.answer then return "Claude: " .. tostring(Nav.answer.a or "") .. "  (click to hide)", "80ff80", true end
    if how then return how.text, "80e0ff", "how" end
    return O.Line() or "", "80c0ff"
  end
  if urgent then return urgent, "ff6050" end
  -- Hearthstone advice the quest item pushed off the Use row (the hearth icon comes along).
  if hearth then return hearth.text, "c080ff", "hearth" end
  -- #89: "Route updated: ..." for a minute after the live re-planner changed the route (click hides it)
  local rp = DR.Replan and DR.Replan.Notice and DR.Replan:Notice()
  if rp then return rp.text, "80c0ff", "replan" end
  -- #99: dungeon mode (Dungeon.lua): a loot roll's advice, the next boss inside, the run line after a run
  local okDg, dg = pcall(function() return DR.Dungeon and DR.Dungeon:TipLine(Nav) end)
  if not okDg then DR:Error("ui dungeon", dg) end
  -- the next boss is on NOW and in the GEAR tile, not a third time here (with the tile off this stays its only place)
  if okDg and type(dg) == "table" and dg.kind == "boss" and UI.GearTileShown() then dg = nil end
  if okDg and type(dg) == "table" and dg.text and dg.prio then UI.dungeonTip = dg return dg.text, dg.color, "dungeon" end
  -- Clickable offers: an upgrade in your bags, then what this merchant or mailbox can do.
  local g = Nav.GearOffer and Nav:GearOffer()
  if g and not refusedKey(gearKey(g)) then
    setOffer(gearKey(g), "gear")
    return format("Equip %s%s - click", tostring(g.name or g.link), g.reason and (" (" .. tostring(g.reason) .. ")") or ""),
      "ff9020", "gear"
  end
  local b = Nav.atMerchant and Nav.buyOffer
  if b and not refusedKey("buy:" .. tostring(b.name)) then
    setOffer("buy:" .. tostring(b.name), "buy")
    return format("Buy %d %s (%s) - click", b.count, tostring(b.name), Nav.FmtMoney(b.cost)), "40ff80", "buy"
  end
  -- #54: a recipe this merchant sells that you'd use now (Craft:ScanMerchant; gold "+" on its slot)
  local rc = Nav.atMerchant and DR.Craft and DR.Craft.merchantTip
  if type(rc) == "table" and rc.text then return rc.text .. " - click", "ffd040", "recipe" end
  -- #174: the items by name (Bank.MailPhrase: {long, mid, short}; the shorter ones are the row's short forms)
  UI.mailShort = nil
  -- head: "Next letter: " in place of the "Mail " the phrases start with (a run's next letter)
  local function phrase(items, to, head)
    local B = DR.Bank
    if not (B and B.MailPhrase) then return nil end
    local ok, ph = pcall(B.MailPhrase, items, to)
    if not ok then DR:Error("ui mail phrase", ph) return nil end
    if type(ph) ~= "table" or type(ph[1]) ~= "string" then return nil end
    local function form(t) return (head and (head .. t:gsub("^Mail ", "")) or t) .. " - click" end
    local short = {}
    for k = 2, 3 do if type(ph[k]) == "string" then short[#short + 1] = form(ph[k]) end end
    UI.mailShort = short
    return form(ph[1])
  end
  local m = Nav.atMailbox and not Nav.mailRun and Nav.mailOffer
  if m and not refusedKey("mail:" .. tostring(m.to)) then
    setOffer("mail:" .. tostring(m.to), "mail")
    -- new #115: several alts in one run: "... to Testalt, Testbank"
    local who = type(m.recipients) == "table" and #m.recipients > 1 and table.concat(m.recipients, ", ") or m.to
    local t = phrase(m.items, who)
    if t then return t, "80c0ff", "mail" end
    return format("Mail %d item%s to %s - click", #m.items, #m.items == 1 and "" or "s", tostring(who)), "80c0ff", "mail"
  end
  -- new #115: TSM sends: our offer stands down, the marks in the bags say what goes where
  local tm = Nav.atMailbox and Nav.mailTsm
  if type(tm) == "table" and not Nav.mailRun and not refusedKey("mailtsm") then
    setOffer("mailtsm", "mail")
    return format("%d item%s marked for %s: send %s with TSM Mailing", tm.n, tm.n == 1 and "" or "s", table.concat(tm.to, ", "),
      tm.n == 1 and "it" or "them"), "80c0ff", "mailtsm"
  end
  -- #172: one letter per click (SendMail needs it): the next one of a run
  local mr = Nav.atMailbox and Nav.mailRun
  if mr and mr.ready then
    local left = Nav.MailLeft and Nav.MailLeft(mr) or 0
    local rest = {}
    for k = tonumber(mr.idx) or 1, type(mr.items) == "table" and #mr.items or 0 do rest[#rest + 1] = mr.items[k] end
    local t = #rest > 0 and phrase(rest, rest[1].to or mr.to, "Next letter: ") or nil
    if t then return t, "80c0ff", "mailnext" end
    return format("Mail the next letter to %s (%d item%s left) - click", tostring(mr.to), left, left == 1 and "" or "s"),
      "80c0ff", "mailnext"
  end
  -- new #89: the account: the helper's send and the main's take at a mailbox, the one-time offer of a helper
  local okAc, ac = pcall(function() return DR.Account and DR.Account:Tip(Nav) end)
  if not okAc then DR:Error("ui account", ac) end
  if okAc and type(ac) == "table" and ac.text then
    if ac.key and not refusedKey(ac.key) then setOffer(ac.key, "account") end
    return ac.text, ac.color or "80c0ff", "account"
  end
  -- #70: someone in chat is looking for a group quest you have (or players around its camp)
  local okGr, go = pcall(function() return DR.Group and DR.Group:Offer(Nav) end)
  if not okGr then DR:Error("ui group", go) end
  if okGr and type(go) == "table" and go.text then return go.text, "60e0ff", "group" end
  -- the XP buff to use now is a NOW row (UI.BuffRow, #143), not a tip
  -- #78: at the auction house, the XP food the plan says to buy (while the price is right)
  local okF, fo = pcall(function() return DR.XPBuff and DR.XPBuff.FoodOffer and DR.XPBuff:FoodOffer(Nav) end)
  if not okF then DR:Error("ui xpfood", fo) end
  if okF and type(fo) == "table" and fo.text then UI.foodTip = fo.tip return fo.text, "80ff80", "xpfood" end
  -- new #131: the campfire's Boosted Rest (XPBuff.lua: unverified effect, neutral words)
  local okR, ro = pcall(function() return DR.XPBuff and DR.XPBuff.FireOffer and DR.XPBuff:FireOffer(Nav) end)
  if not okR then DR:Error("ui xpfire", ro) end
  if okR and type(ro) == "table" and ro.text then setOffer(ro.key, "xpbuff") return ro.text, "80ff80", "xpfire" end
  if Nav.answer then return "Claude: " .. tostring(Nav.answer.a or "") .. "  (click to hide)", "80ff80", true end
  -- #85 (Live): Find Minerals / Find Herbs is off: click turns it on, right-click: not for 30 min
  local lo = DR.Live and DR.Live.offer
  if type(lo) == "table" and lo.text then return lo.text, lo.color or "ffd060", "live" end
  if how then return how.text, "80e0ff", "how" end -- #90: how to do the quest you're on
  -- The router's live advice (leave this camp, contested, held for a level), version 2 only.
  local advice, decisions = UI.RouterTips()
  if advice[1] then setOffer(UI.routerKeys and UI.routerKeys[1], "router") return advice[1], "ffb060" end
  local d = Nav.dropOffer
  if d and refusedKey("drop") then d = nil end -- blocked or put off (new #106)
  if d then setOffer("drop", "drop") end
  if d and d.tip then return d.tip .. " - click", "ffb000", "drop" end -- #68: waste of time
  if d then
    return format("Quest log %d/%d: click to drop %d off-route quest%s", d.have, d.cap, #d.ids, #d.ids == 1 and "" or "s"),
      "ffb000", "drop"
  end
  -- At an inn worth binding at (only while you stand there; once per inn per session).
  if Nav.bindAdvice then return Nav.bindAdvice, "c080ff" end
  if Nav.logoffAdvice then return Nav.logoffAdvice, "a0c0ff" end -- #60: rested XP for next session
  local tip, fresh = Nav:Tip()
  if tip and fresh then return tip, "ffffcc" end
  local pool = {}
  if Nav.hearthSoon then pool[#pool + 1] = { Nav.hearthSoon, "c080ff" } end
  if Nav.hearthPassive then pool[#pool + 1] = { Nav.hearthPassive, "a090c0" } end -- #164: a held Hearthstone, passive
  if extra and extra ~= "" then pool[#pool + 1] = { extra, "9a9a9a" } end -- the Next row an errand took
  for _, a in ipairs(decisions) do pool[#pool + 1] = { a, "ffb060" } end
  for _, a in ipairs(UI.ProfTips(Nav)) do pool[#pool + 1] = { a, "ffa040" } end
  local okG, gt = pcall(gearTips) -- #44: gear goal, variant, crates
  for _, a in ipairs(okG and type(gt) == "table" and gt or {}) do pool[#pool + 1] = { a, "ff9020" } end
  for _, a in ipairs(Nav.adjust or {}) do pool[#pool + 1] = { a, "ffa040" } end
  for _, l in ipairs(liveRest or {}) do pool[#pool + 1] = { l, "d8d0a0" } end
  if tip and not UI.ProfTileSays(tip) then pool[#pool + 1] = { tip, "9a9a9a" } end
  -- #78: a COOK step ahead: "Cook 6 Boiled Clams at the fire ahead (+5% for 90 min)" (hover: what it takes)
  local okC, ct = pcall(function() return DR.XPBuff and DR.XPBuff.FoodTips and DR.XPBuff:FoodTips(Nav) end)
  if not okC then DR:Error("ui cook", ct) end
  for _, c in ipairs(okC and type(ct) == "table" and ct or {}) do pool[#pool + 1] = { c.text, "ffc080", "xpfood", c.tip } end
  -- #79: the gold line to the level-40 milestone takes its turn in the rotation (hover: the budget)
  local okB, bt, bc = pcall(function() if DR.Budget then return DR.Budget:Line(Nav.route) end end)
  if not okB then DR:Error("ui budget", bt) end
  if okB and bt then pool[#pool + 1] = { bt, bc or "a0d8a0", "budget" } end
  if okDg and type(dg) == "table" and dg.text then pool[#pool + 1] = { dg.text, dg.color, "dungeon", dg } end -- #99
  -- #121: the alternative route takes its turn ("Alt: Loch Modan, +4 min to level 10"): a click takes it
  local okA, al = pcall(function() return DR.Replan and DR.Replan.AltLine and DR.Replan:AltLine() end)
  if not okA then DR:Error("ui alt", al) end
  if okA and al then pool[#pool + 1] = { al .. " - click", "80c0ff", "alt" } end
  if #pool == 0 then return "", "9a9a9a" end
  local pick = pool[floor(GetTime() / TIP_ROTATE) % #pool + 1]
  UI.tipRotates = #pool > 1 -- (#1009: the line moves with the clock)
  if pick[3] == "xpfood" then UI.foodTip = pick[4] end
  if pick[3] == "dungeon" then UI.dungeonTip = pick[4] end
  return pick[1], pick[2], pick[3]
end
UI.TipText = tipText -- (the tests)

-- The tip row's shorter wordings, longest first, each a sentence that still reads; the full text is the hover.
function UI.TipForms(text)
  local out, cur = {}, tostring(text or "")
  local function push(t)
    t = t:gsub("%s+$", "")
    if #t >= 10 and #t < #cur then out[#out + 1] = t; cur = t end
  end
  push((cur:gsub(",? next: .*$", "")))
  push((cur:gsub("(%)): [^:]*$", "%1")))
  push((cur:gsub(" %- click$", "")))
  push((cur:gsub(" %b()$", "")))
  push((cur:gsub(" %- .*$", "")))
  return out
end

-- #296: the plan's drift in time (seconds, positive: behind) as a tone: "ahead" and "plan" green, "little" (5 to 10 min
-- behind) yellow, "far" (past Nav.BEHIND_DRIFT_MIN) red. -> tone, {r, g, b}, hex; nil without a drift.
UI.DRIFT_RGB = { ahead = { 0.25, 0.85, 0.3 }, plan = { 0.25, 0.85, 0.3 }, little = { 0.95, 0.85, 0.2 }, far = { 0.9, 0.3, 0.25 } }
UI.DRIFT_HEX = { ahead = "40d94d", plan = "40d94d", little = "f2d933", far = "e64d40" }
function UI.DriftTone(drift)
  drift = tonumber(drift)
  if not drift then return nil end
  local far = ((DR.Nav and DR.Nav.BEHIND_DRIFT_MIN) or 10) * 60
  local tone = drift <= -300 and "ahead" or drift < 300 and "plan" or drift <= far and "little" or "far"
  return tone, UI.DRIFT_RGB[tone], UI.DRIFT_HEX[tone]
end

-- #296: the drift in words, "12 min behind" / "30 min ahead" / "on plan" (under 5 min); long, short.
function UI.DriftWords(drift)
  drift = tonumber(drift)
  if not drift then return nil end
  local a = math.abs(drift)
  if a < 300 then return "on plan", "on plan" end
  local m = floor(a / 60 + 0.5)
  local t = m < 120 and (m .. " min") or format("%d h %d m", floor(m / 60), m % 60)
  return format("%s %s", t, drift > 0 and "behind plan" or "ahead of plan"), format("%s %s", t, drift > 0 and "behind" or "ahead")
end

-- #296: the drift, coloured, longest form first: the row under the level bar when it has no level-up time (UI.BarLabels).
function UI.DriftLabels(drift)
  local long, short = UI.DriftWords(drift)
  if not long then return nil end
  local _, _, hex = UI.DriftTone(drift)
  local out = { "|cff" .. hex .. long .. "|r" }
  if short ~= long then out[2] = "|cff" .. hex .. short .. "|r" end
  return out
end

-- The XP/h bar: you (rolling 30 min) against the route's median, plan and best.
function UI.BarValues(Nav)
  local r = Nav.route or {}
  local x = type(r.xph) == "table" and r.xph or {}
  local you = Nav.Pace30 and Nav:Pace30() or nil
  local xph, activeMin = Nav:Pace()
  if not you and activeMin and activeMin >= 5 then you = xph end
  local plan = UI.PlanXPH(Nav)
  local median, best = tonumber(x.median), tonumber(x.best)
  -- Version 2: the Monte Carlo band; the plan is its P50.
  local p10, p50, p90 = DR.Band(r)
  local uncal = type(r.calib) == "table" and r.calib.ok == false
  -- Scale on plan, median, the band and you: a dungeon burst can inflate best far past them.
  local scaleMax = max(plan or 0, median or 0, you or 0, p50 and p90 or 0) * (p50 and 1.15 or 1.35)
  if scaleMax <= 0 then scaleMax = 1 end
  -- #296: the gauge's colour is the plan's drift (UI.DriftTone), not your XP/h; a route without a plan is not coloured
  local drift = Nav.DriftNow and Nav.DriftNow()
  local tone, color = UI.DriftTone(drift)
  color = color or { 0.62, 0.62, 0.62 }
  -- "You" only with a pace (or "You -" after 5 active minutes without one); "~" before the plan = uncalibrated; the
  -- range shares its "k": "(8.8-10.2k)". #143: "You 8.0k/h · Plan 14.6k/h", the shortest form without the "/h".
  local spread = ""
  if plan and p50 and p10 and p90 and p90 > p10 then
    local lo = fmtK(p10)
    if p10 >= 1000 and p90 >= 1000 then lo = lo:gsub("k$", "") end
    spread = format(" (%s%s%s)", lo, EN, fmtK(p90))
  end
  -- the label in decreasing length; Refresh shows the first one that fits the row
  local function build(ph, withSpread, medWord)
    local parts = {}
    if you then parts[#parts + 1] = "You " .. fmtK(you) .. ph
    elseif activeMin and activeMin >= 5 then parts[#parts + 1] = "You " .. EM end
    if plan then
      parts[#parts + 1] = "|cffffd040Plan " .. (uncal and "~" or "") .. fmtK(plan) .. ph .. (withSpread and spread or "") .. "|r"
    end
    if median and medWord then parts[#parts + 1] = "|cffd0d0d0" .. medWord .. " " .. fmtK(median) .. ph .. "|r" end
    return table.concat(parts, DOT)
  end
  local labels = { build("/h", true, "Median"), build("/h", false, "Median"), build("/h", false, "Med"), build("/h", false, nil),
    build("", false, nil) }
  return {
    you = you, median = median, plan = plan, best = best, scaleMax = scaleMax, color = color,
    p10 = p50 and p10 or nil, p90 = p50 and p90 or nil, uncalibrated = uncal,
    behind = tone == "far" or (drift == nil and you ~= nil and not (Nav.AtMax and Nav.AtMax()) and DR.BehindPlan(you, r)) or false,
    drift = drift, tone = tone, driftLabels = UI.DriftLabels(drift),
    bestOff = best ~= nil and best > scaleMax, label = labels[1], labels = labels,
  }
end

-- The first label that fits width px by measure(text) (GetUnboundedStringWidth); the last one
-- when none does. A measure that gives no number (an old client, the headless tests) fits.
function UI.FitLabel(labels, width, measure)
  for _, l in ipairs(labels) do
    local w = measure and measure(l)
    if type(w) ~= "number" or w <= width then return l end
  end
  return labels[#labels]
end

-- #143: the XP card: the level bar (bevelled fill, recessed track, glow, rested segment, "12,340 / 54,200 · 23%"), and
-- under it the pace gauge (PACE_W): your XP/h fill, the P10-P90 strip, plan and median markers, your best 30 minutes.
UI.XPBAR_W, UI.XPBAR_H = INNER, 12
UI.PACE_W, UI.PACE_H = 104, 4
UI.XPBAR_COLOR = { fill = { 0.32, 0.56, 1 }, rested = { 0.62, 0.78, 1, 0.42 }, glow = { 0.6, 0.8, 1, 0.75 } }

-- 12340 -> "12,340"
function UI.Commas(n)
  n = floor((tonumber(n) or 0) + 0.5)
  local s = tostring(math.abs(n))
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse():gsub("^,", "")
  return (n < 0 and "-" or "") .. out
end

-- The game's max level (GetMaxPlayerLevel, 60 without one); whether Nav's character is at it (#1206).
function UI.MaxLevel()
  local m = GetMaxPlayerLevel and DR.Plain and DR.Plain(GetMaxPlayerLevel())
  if type(m) ~= "number" or m <= 1 then m = 60 end
  return m
end
function UI.AtMaxLevel(Nav)
  local lvl = tonumber(Nav and Nav.MyLevel and Nav.MyLevel() or nil)
  return lvl ~= nil and lvl >= UI.MaxLevel()
end

-- #1206: the label row under the level bar for rows: its forms (Refresh fits one), nil without a bar. Pure.
-- #1420: "Level up in 2h10m"; without an estimate the drift, unless the caption says it (rows.driftText).
function UI.BarLabels(rows)
  local b = type(rows) == "table" and rows.bar
  if type(b) ~= "table" then return nil end
  if rows.progress then return { rows.progress.label } end
  if b.planning and b.labels then return b.labels end
  local up = tostring(rows.levelUp or "")
  if up ~= "" then return { "|cffe0e0e0" .. up:sub(1, 1):upper() .. up:sub(2) .. "|r" } end
  return not rows.driftText and b.driftLabels or { "" }
end

-- The level bar's numbers: {cur, max, rested, frac, restFrac, pct, text, restText, maxLevel}. Pure but for the
-- game's XP calls (Nav.MyXP / MyXPMax, GetXPExhaustion, plain in combat). #1246: at max level a plan code's bar (PlanCodeTime.lua).
function UI.XPBarValues(Nav)
  local cur = tonumber(Nav and Nav.MyXP and Nav.MyXP() or nil) or 0
  local mx = tonumber(Nav and Nav.MyXPMax and Nav.MyXPMax() or nil) or 0
  local rested = 0
  if GetXPExhaustion then
    local ok, v = pcall(GetXPExhaustion)
    rested = ok and tonumber(DR.Plain(v)) or 0
  end
  if UI.AtMaxLevel(Nav) then
    local PT = DR.PlanCode and DR.PlanCode.Time -- #1246: a plan code's progress
    local pv = PT and PT.Values()
    if pv then return pv end
    return { cur = 0, max = 0, rested = 0, frac = 1, restFrac = 0, pct = 100, text = "Level " .. UI.MaxLevel(), maxLevel = true }
  end
  local frac = mx > 0 and max(0, min(1, cur / mx)) or 0
  local restFrac = (mx > 0 and rested > 0) and min(1 - frac, rested / mx) or 0
  local pct = floor(frac * 100)
  local v = { cur = cur, max = mx, rested = rested, frac = frac, restFrac = restFrac, pct = pct }
  v.text = mx > 0 and format("%s / %s%s%d%%", UI.Commas(cur), UI.Commas(mx), DOT, pct) or ""
  if rested > 0 and mx > 0 then v.restText = format("%d%% rested", floor(rested / mx * 100 + 0.5)) end
  return v
end

-- Where the level bar's pieces go, in px from its left over width w: fill {x, w}, rested {x, w} (after the
-- fill, cut at the bar's end), spark (the fill's leading edge; nil without a fill). Pure.
function UI.BarSegments(v, w)
  w = w or UI.XPBAR_W
  v = type(v) == "table" and v or {}
  local fw = floor(w * (tonumber(v.frac) or 0) + 0.5)
  local rw = floor(w * (tonumber(v.restFrac) or 0) + 0.5)
  if fw + rw > w then rw = w - fw end
  return { fill = { x = 0, w = fw }, rested = { x = fw, w = max(0, rw) }, spark = fw > 0 and fw < w and fw or nil }
end

-- Where the pace gauge's pieces go, in px over width w, from UI.BarValues: you (the fill's width), plan,
-- median and best (marker x, nil when off the scale or unknown), band {x, w} or nil. Pure.
function UI.PaceMarks(b, w)
  w = w or UI.PACE_W
  b = type(b) == "table" and b or {}
  local sc = tonumber(b.scaleMax) or 0
  local out = { you = 0 }
  if sc <= 0 then return out end
  local function at(v)
    v = tonumber(v)
    if not v or v < 0 or v > sc then return nil end
    return floor(w * v / sc + 0.5)
  end
  out.you = at(min(tonumber(b.you) or 0, sc)) or 0
  out.plan, out.median, out.best = at(b.plan), at(b.median), at(b.best)
  if b.p10 and b.p90 and b.p90 > b.p10 then
    local x0, x1 = at(min(b.p10, sc)), at(min(b.p90, sc))
    if x0 and x1 then out.band = { x = x0, w = max(1, x1 - x0) } end
  end
  return out
end

-- #153: the locals the later parts use (each re-localizes them from UI._)
UI._.refusedKey, UI._.tipText = refusedKey, tipText
