-- PlanPage, part 2/5 (#153): the grind and detail lines, the window rows, priced against played, the splits, commands.
local _, DR = ...
local PP = DR.PlanPage
local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, max = math.floor, math.max
-- the earlier parts' locals (PP._)
local DOT, say, hours, zone, titleOf = PP._.DOT, PP._.say, PP._.hours, PP._.zone, PP._.titleOf
local mobName, count = PP._.mobName, PP._.count
-- #116: a mob's levels from the quest data ("36-38"), else the given level, else nil
function PP.MobLevels(id, ml)
  local db = _G.NpcDB
  local lo, hi
  if db and db.Get and id then
    local ok1, a = pcall(db.Get, id, "minLevel")
    local ok2, b = pcall(db.Get, id, "maxLevel")
    lo, hi = ok1 and tonumber(a) or nil, ok2 and tonumber(b) or nil
  end
  lo, hi = lo or hi or tonumber(ml), hi or lo or tonumber(ml)
  if not lo then return nil end
  return lo == hi and tostring(floor(lo)) or format("%d-%d", floor(lo), floor(hi))
end
-- #116: a grind as a suggestion: "Grind Raptors in Stranglethorn Vale, level 36-38, until level 38" (each part only
-- when known; no name for nil, "grind" or an unknown NPC's "npc 123")
function PP.GrindText(name, map, levels, upto)
  local ok = type(name) == "string" and name ~= "" and name:lower() ~= "grind" and not name:find("^npc %d+$") and name ~= "mobs"
  local nm = ok and (" " .. name) or ""
  return "Grind" .. nm .. (map and (" in " .. zone(map)) or "") .. (levels and (", level " .. levels) or "")
    .. (tonumber(upto) and (", until level " .. DR.Lv(upto)) or "")
end
-- #116: a stay's grinds as suggestions: the rows of one mob at one place (the record's XP steps) are one line, until
-- the last row's level -> {text, place} each
function PP.GrindLines(s)
  local out, last = {}, nil
  for _, g in ipairs(type(s) == "table" and type(s.grinds) == "table" and s.grinds or {}) do
    if type(g) == "table" then
      local key = format("%s:%s:%d:%d", tostring(g.map), tostring(g.mob), floor(tonumber(g.x) or -1), floor(tonumber(g.y) or -1))
      if last and last.key == key then
        last.upto = math.max(last.upto or 0, tonumber(g.untilLevel) or 0)
      else
        last = { key = key, g = g, upto = tonumber(g.untilLevel) }
        out[#out + 1] = last
      end
    end
  end
  for k, r in ipairs(out) do
    local g = r.g
    local place = (tonumber(g.x) and tonumber(g.y)) and { map = g.map, x = tonumber(g.x), y = tonumber(g.y) } or nil
    out[k] = { text = PP.GrindText(mobName(g.mob), g.map, PP.MobLevels(g.mob, g.ml), r.upto ~= 0 and r.upto or nil), place = place }
  end
  return out
end

-- One stay opened: its quests (titles from the client, else the quest ID), grinds, hand-ins.
function PP.Detail(p, i)
  local s = p.stays[i]
  if type(s) ~= "table" then return nil end
  local out = {}
  local r = PP.Stay(p, i)
  out[1] = format("%s %s%s%s", zone(s.map), PP.Levels(p, i, " to ") or "?", DOT, r.time)
  local function list(label, ids)
    local n = count(ids)
    if n == 0 then out[#out + 1] = "  " .. label .. ": none" return end
    local names = {}
    for _, q in ipairs(ids) do names[#names + 1] = titleOf(q) end
    out[#out + 1] = format("  %s (%d): %s", label, n, table.concat(names, ", "))
  end
  list("Quests", s.quests)
  if count(s.grinds) == 0 then
    out[#out + 1] = "  Grinds: none"
  else
    out[#out + 1] = format("  Grinds (%d):", count(s.grinds))
    for _, g in ipairs(s.grinds) do
      if type(g) == "table" then
        local upto = g.untilLevel and ("until level " .. DR.Lv(g.untilLevel)) or "until the route's level"
        if tonumber(g.untilXP) then upto = upto .. format(" (%s XP)", tostring(floor(tonumber(g.untilXP)))) end
        out[#out + 1] = format("    %s%s at %s %s,%s %s", mobName(g.mob), g.ml and (" (level " .. tostring(g.ml) .. ")") or "",
          zone(g.map), tostring(g.x or "?"), tostring(g.y or "?"), upto)
      end
    end
  end
  list("Hand-ins", s.handins)
  return out
end

-- The decisions, newest last: {time, kind, text} lines of plan.log, the last `n` (default 10).
function PP.LogLines(p, n)
  local out = {}
  local log = type(p) == "table" and type(p.log) == "table" and p.log or {}
  n = tonumber(n) or 10
  for i = max(1, #log - n + 1), #log do
    local e = log[i]
    if type(e) == "table" then
      local t = tonumber(e.t)
      local when = t and (date and date("%H:%M:%S", t)) or "?"
      out[#out + 1] = format("%s  %s  %s", tostring(when), tostring(e.kind or "?"), tostring(e.text or ""))
    end
  end
  return out
end

-- The window's pieces (the step window in ui/ calls these)
-- The head hover's lines for the arrival: the time, its band, the pace it is priced at, the drift.
function PP.EtaTip(p)
  local e = type(p) == "table" and p.eta
  local forms = PP.Eta(p)
  if not (forms and type(e) == "table") then return {} end
  local out = { { gap = true }, { title = "Arrival" } }
  out[#out + 1] = { "Time", forms[#forms] .. " of play" } -- the shortest form is the bare "60 in ~200 h"
  local a = PP.Arrival(p)
  local lo, hi = a.lo, a.hi
  local side = a.gather + a.craft >= 5 / 60 and ", plus gathering and crafting" or ""
  -- #365: lo, hi are the re-time's mean -+ 1.2816 sd (Plan.AtlasRetime): its 10th and 90th percentiles
  out[#out + 1] = { "Band", lo and format("%s to %s h: 8 in 10 of the model's tries of this plan end in it, x the pace%s",
    hours(lo), hours(hi), side) or "not measured yet" }
  out[#out + 1] = { "Pace", format("x%.2f: the priced plan x the pace", tonumber(e.pace) or 0) }
  local d = PP.DriftText(PP.Drift(p))
  out[#out + 1] = { "Drift", (d or "under 5 min") .. ": your play since your first plan against its price for the "
    .. "same progress, x the pace (kept across a new plan or a re-route)" }
  -- #265: the time at a mailbox, the auction house or the bank is play, on its own line
  local off = tonumber(p.off)
  if off and off >= 60 then
    out[#out + 1] = { "Errands", format("%d min at a mailbox, the auction house or the bank: counted as play", floor(off / 60 + 0.5)) }
  end
  -- new #83: the XP and gold prices, when the record holds them
  local x = type(e.xp) == "table" and tonumber(e.xp.bid) and e.xp
  if x then out[#out + 1] = { "XP", format("more saves ~%.2f s, less costs ~%.2f s an XP", x.bid, tonumber(x.ask) or 0) } end
  local g = type(e.gold) == "table" and tonumber(e.gold.sec) and e.gold
  if g then out[#out + 1] = { "Gold", format("~%.3f s a copper", g.sec) } end
  local ux, ug = PP.InUseText() -- #262: what the readers use now
  if ux then out[#out + 1] = { "XP in use", ux:sub(#"XP in use: " + 1) } end
  if ug then out[#out + 1] = { "Gold in use", ug:sub(#"Gold in use: " + 1) } end
  return out
end

-- rows.then / rows.eta for the NEXT card and the XP card; nothing without an active plan.
function PP.WindowRows(rows)
  local p = PP.Active()
  if not (p and type(rows) == "table") then return end
  local forms = not (DR.Nav and DR.Nav.AtMax and DR.Nav.AtMax()) and PP.Eta(p) -- #1162: no "60 in ~h" at 60
  if forms then
    rows.eta = forms
    -- #296: the drift tail of the caption's forms is coloured by its tone
    local d = PP.Drift(p)
    rows.driftText = PP.DriftText(d)
    local _, _, hex = DR.UI.DriftTone(d)
    rows.driftHex = hex
    local head = rows.tips and rows.tips.head
    if type(head) == "table" then
      for _, l in ipairs(PP.EtaTip(p)) do head[#head + 1] = l end
    end
  end
  if rows.nextCaption or rows.death then return end
  local text, f, tip = PP.ThenRow(p)
  if text and type(rows.short) == "table" then
    rows["then"] = "|cffc0c0c0" .. text .. "|r"
    local sh = {}
    for k = 2, #f do sh[k - 1] = "|cffc0c0c0" .. f[k] .. "|r" end
    rows.short["then"] = sh
    if type(rows.tips) == "table" then rows.tips["then"] = tip end
  end
end

-- Priced against played (new #91): the `sy` stay records (SPEC.md 2b) matched to the plan's stays
-- The `sy` records of the saved sessions since `since` (epoch), oldest first, as tables:
-- {zone, map, l0, l1, hub, secs, priced, fight, travel, town, dead, idle, at}. Read again only when the log grew.
local syCache
function PP.StayRecords(since)
  since = tonumber(since) or 0
  local list = type(DingRushLog) == "table" and type(DingRushLog.sessions) == "table" and DingRushLog.sessions or {}
  local sent = type(DingRushLog) == "table" and type(DingRushLog.sent) == "table" and DingRushLog.sent.list
  sent = type(sent) == "table" and sent or {}
  local last = list[#list]
  local sig = format("%d:%d:%d:%d:%d", #list, DR.Recs.Count(last),
    since, tonumber(type(last) == "table" and last.start) or 0, #sent)
  if syCache and syCache.sig == sig then return syCache.out end
  local out, from = {}, {}
  for _, e in ipairs(sent) do -- #1026: the freed sessions keep their sy records
    if type(e) == "table" and type(e.sy) == "table" then from[#from + 1] = { start = e.start, recs = e.sy } end
  end
  for _, s in ipairs(list) do from[#from + 1] = s end
  for _, s in ipairs(from) do
    if DR.Recs.Has(s) then
      local st = tonumber(s.start) or 0
      local lastT = tonumber(tostring(DR.Recs.Last(s)):match("^[^,]*,([%d%.]+)"))
      for _, r in ipairs((not lastT or st + lastT >= since) and DR.Recs.Prefix(s, "sy,") or {}) do
        local f = {}
        for part in (r .. ","):gmatch("(.-),") do f[#f + 1] = part end
        local at = st + (tonumber(f[2]) or 0)
        if at >= since and tonumber(f[8]) then
          out[#out + 1] = { zone = f[3], map = tonumber(f[4]), l0 = tonumber(f[5]), l1 = tonumber(f[6]), hub = f[7],
            secs = tonumber(f[8]), priced = tonumber(f[9]), fight = tonumber(f[10]) or 0, travel = tonumber(f[11]) or 0,
            town = tonumber(f[12]) or 0, dead = tonumber(f[13]) or 0, idle = tonumber(f[14]) or 0, at = at,
            -- #265: followed, taxi, boat, mount, errand; the priced part by kind (Plan.Kinds.Split's names)
            followed = tonumber(f[15]), taxi = tonumber(f[16]), boat = tonumber(f[17]), mount = tonumber(f[18]),
            errand = tonumber(f[19]), pt = tonumber(f[20]), pk = tonumber(f[21]), pf = tonumber(f[22]),
            pg = tonumber(f[23]), pfi = tonumber(f[24]), pw = tonumber(f[25]), pfl = tonumber(f[26]),
            pbt = tonumber(f[27]) }
        end
      end
    end
  end
  if #sent > 0 then table.sort(out, function(x, y) return x.at < y.at end) end -- a kept session may be older
  syCache = { sig = sig, out = out }
  return out
end

local SPLIT = { "fight", "travel", "town", "dead", "idle" }

-- The pace the plan prices at: eta.pace, else Plan.K.pace, else 1.
local function paceOf(p)
  local e = type(p.eta) == "table" and tonumber(p.eta.pace)
  if e and e > 0 then return e end
  local K = DR.Plan and DR.Plan.K
  return K and tonumber(K.pace) or 1
end

-- One stay against the recorder: {i, zone, enter, leave, state, priced, paced, played, from = "sy" | "plan" | nil,
-- n = records, diff = played less paced, fight/travel/town/dead/idle (from the records only)}. Records match when they
-- began at or after the plan was made, in this stay's map (or a zone of its name), at a level from enter up to leave.
function PP.StayRow(p, i, recs)
  local s = p.stays[i]
  if type(s) ~= "table" then return nil end
  local cur = PP.Cur(p)
  local r = { i = i, zone = zone(s.map), enter = s.enter, leave = s.leave, priced = tonumber(s.sec),
    state = s.done and "done" or (i == cur and "now" or "later") }
  r.paced = r.priced and r.priced * paceOf(p) or nil
  recs = recs or PP.StayRecords(p.made)
  local lo, hi = tonumber(s.enter), tonumber(s.leave)
  local n, tot = 0, { secs = 0, fight = 0, travel = 0, town = 0, dead = 0, idle = 0 }
  local KS = DR.PlanKinds
  local kinds, kindsPriced -- #265: priced against played by kind (Plan.Kinds.Split), summed over the records
  for _, x in ipairs(recs) do
    local inMap = (x.map and x.map == s.map) or (x.zone and x.zone == r.zone)
    local inBand = x.l0 and lo and x.l0 >= lo and (not hi or hi <= lo or x.l0 < hi)
    if inMap and inBand then
      n = n + 1
      for k, v in pairs(tot) do tot[k] = v + (x[k] or 0) end
      if KS then
        kinds = KS.Add(kinds, KS.Split(x))
        if x.pt ~= nil then kindsPriced = true end
      end
    end
  end
  -- (no record holds a priced part: a finished stay's own price by kind, when the plan has it)
  if kinds and not kindsPriced and s.done and type(s.pk) == "table" then
    local own = KS.Split({ pt = s.pk.t, pk = s.pk.k, pf = s.pk.f, pg = s.pk.g, pfi = (s.pk.kf or 0) + (s.pk.gf or 0),
      pw = (s.pk.kw or 0) + (s.pk.gw or 0), pfl = s.pk.fl, pbt = s.pk.bt })
    for k, v in pairs(kinds) do v.priced = own[k] and own[k].priced end
  end
  r.kinds = kinds
  r.n = n
  if n > 0 then
    r.played, r.from = tot.secs, "sy"
    for _, k in ipairs(SPLIT) do r[k] = tot[k] end
  elseif tonumber(s.played) and tonumber(s.played) > 0 then
    r.played, r.from = tonumber(s.played), "plan"
  end
  if r.played and r.paced then r.diff = r.played - r.paced end
  return r
end

-- The stays that have started (done, and the current one so far), as StayRow tables, and the totals over the finished
-- ones with data (the stay in progress is shown, with no difference, and is not in the totals).
function PP.StayRows(p)
  local rows, recs = {}, PP.StayRecords(p.made)
  local tot = { priced = 0, paced = 0, played = 0, fight = 0, travel = 0, town = 0, dead = 0, idle = 0, n = 0, missing = 0 }
  for i = 1, #p.stays do
    local r = PP.StayRow(p, i, recs)
    if r and r.state ~= "later" then
      rows[#rows + 1] = r
      if r.state == "now" then r.diff = nil end -- a stay in progress is not priced against a part of it
      if r.state == "done" then
        tot.n = tot.n + 1
        if r.played then
          tot.priced, tot.paced, tot.played = tot.priced + (r.priced or 0), tot.paced + (r.paced or 0), tot.played + r.played
          for _, k in ipairs(SPLIT) do tot[k] = tot[k] + (r[k] or 0) end
          if r.kinds and DR.PlanKinds then tot.kinds = DR.PlanKinds.Add(tot.kinds, r.kinds) end
        else
          tot.missing = tot.missing + 1
        end
      end
    end
  end
  tot.diff = tot.played - tot.paced
  return rows, tot
end

-- "+12 m" / "-1 h 05 m" / "0"
local function sfmt(sec)
  sec = tonumber(sec)
  if not sec then return "-" end
  local a = math.abs(sec)
  if floor(a / 60 + 0.5) < 1 then return "0" end
  return (sec < 0 and "-" or "+") .. PP.Fmt(a)
end
local function tfmt(sec) return sec and PP.Fmt(sec) or "-" end
-- a time, or "0" for none (a split bucket that stayed empty)
local function bucket(sec) return (tonumber(sec) or 0) >= 30 and PP.Fmt(sec) or "0" end

-- The audit table as lines: a row per stay that has started and, under it, its split (when sy records hold it), then
-- the totals. A stay without recorder data says so and stays out of the total.
function PP.AuditLines(p)
  local rows, tot = PP.StayRows(p)
  local out = {}
  out[1] = format("audit: the plan's stays, priced x pace %.2f against played (the recorder's sy records)", paceOf(p))
  if #rows == 0 then out[2] = "audit: no stay has started yet" return out end
  out[#out + 1] = " #  levels  zone                      priced   x pace   played   played less x pace (finished stays)"
  for _, r in ipairs(rows) do
    local lv = PP.Levels(p, r.i) or "?"
    local mark = r.state == "now" and " (so far)" or ""
    if r.played then
      out[#out + 1] = format("%2d  %-6s  %-24s  %-7s  %-7s  %-7s  %s%s%s", r.i, lv, r.zone:sub(1, 24), tfmt(r.priced), tfmt(r.paced),
        PP.Fmt(r.played), r.state == "now" and "(so far)" or sfmt(r.diff), "", r.from == "plan" and "  (the plan's own count: no sy record)" or "")
      if r.from == "sy" then
        local bits = {}
        for _, k in ipairs(SPLIT) do bits[#bits + 1] = k .. " " .. bucket(r[k]) end
        out[#out + 1] = "      " .. table.concat(bits, DOT)
        if r.kinds then out[#out + 1] = "      by kind, priced/played: " .. DR.PlanKinds.Line(r.kinds, DOT) end -- #265
      end
    else
      out[#out + 1] = format("%2d  %-6s  %-24s  %-7s  %-7s  no recorder data for this stay%s", r.i, lv, r.zone:sub(1, 24),
        tfmt(r.priced), tfmt(r.paced), mark)
    end
  end
  local have = tot.n - tot.missing
  if have > 0 then
    out[#out + 1] = format("total over %d finished stay%s with data: priced %s, x pace %s, played %s, played less x pace %s", have,
      have == 1 and "" or "s", tfmt(tot.priced), tfmt(tot.paced), tfmt(tot.played), sfmt(tot.diff))
    local bits = {}
    for _, k in ipairs(SPLIT) do bits[#bits + 1] = k .. " " .. bucket(tot[k]) end
    out[#out + 1] = "      " .. table.concat(bits, DOT)
    if tot.kinds then out[#out + 1] = "      by kind, priced/played: " .. DR.PlanKinds.Line(tot.kinds, DOT) end -- #265
  end
  if tot.missing > 0 then
    out[#out + 1] = format("%d stay%s without recorder data (left out of the total)", tot.missing, tot.missing == 1 and "" or "s")
  end
  if DR.PlanKinds then out[#out + 1] = DR.PlanKinds.FactorLine() end -- #265: the factors the records taught
  return out
end

-- Splits (DESIGN-V6 8.1): each level and each stay, planned, took, best
-- The best seconds any character of the account took for level L (DingRushDB.best.lv, which the recorder writes as it
-- sees each level out), and who held it, or nil.
function PP.BestLevel(L)
  local db = type(DingRushDB) == "table" and type(DingRushDB.best) == "table" and DingRushDB.best.lv
  local b = type(db) == "table" and db[L]
  if type(b) == "table" and tonumber(b.sec) then return tonumber(b.sec), b.key end
end

-- The levels of the plan up to the current stay's, each {level, stay, plan (the stay's price x pace shared by its levels),
-- took (this character's seconds for the whole level), best}.
function PP.LevelRows(p)
  local rows, cur = {}, PP.Cur(p)
  local own = type(DingRushLog) == "table" and type(DingRushLog.lvSec) == "table" and DingRushLog.lvSec or {}
  local pace = paceOf(p)
  for i = 1, cur do
    local s = p.stays[i]
    local a, b = type(s) == "table" and tonumber(s.enter), type(s) == "table" and tonumber(s.leave)
    if a and b and b > a then
      for L = a, b - 1 do
        local plan = tonumber(s.sec) and tonumber(s.sec) * pace / (b - a) or nil
        rows[#rows + 1] = { level = L, stay = i, plan = plan, took = tonumber(own[L]), best = (PP.BestLevel(L)) }
      end
    end
  end
  return rows
end

-- The stays' split rows: StayRow plus best (the sum of the best level times when every level of the stay has one) and,
-- for a stay the sy records hold, its split in percent (share) against the share over all the stays with data (all).
function PP.SplitRows(p)
  local rows, tot = PP.StayRows(p)
  for _, r in ipairs(rows) do
    local a, b = tonumber(r.enter), tonumber(r.leave)
    if a and b and b > a then
      local sum = 0
      for L = a, b - 1 do
        local v = PP.BestLevel(L)
        if not v then sum = nil break end
        sum = sum + v
      end
      r.best = sum
    end
    if r.from == "sy" and r.played > 0 then
      r.share, r.all = {}, {}
      for _, k in ipairs(SPLIT) do
        r.share[k] = floor(100 * r[k] / r.played + 0.5)
        r.all[k] = tot.played > 0 and floor(100 * tot[k] / tot.played + 0.5) or 0
      end
    end
  end
  return rows, tot
end

-- The splits as lines {text, stay = i | level = L}: the stays, then the levels (which = "stays" or "levels" for one).
-- The same lines go to chat (/dr splits) and to the page.
function PP.SplitLines(p, which)
  local out = {}
  local function add(t, extra) local l = extra or {}; l.text = t; out[#out + 1] = l end
  if which ~= "levels" then
    add("Stays: plan (priced x pace) / took / best (the sum of the best level times of any character of the account)")
    local rows = PP.SplitRows(p)
    if #rows == 0 then add("  no stay has started yet") end
    for _, r in ipairs(rows) do
      local lv = PP.Levels(p, r.i) or "?"
      add(format("%2d. %-6s %-22s plan %-8s took %-8s best %-8s%s", r.i, lv, r.zone:sub(1, 22), tfmt(r.paced),
        r.played and PP.Fmt(r.played) or "no data", r.best and PP.Fmt(r.best) or "not on record",
        r.state == "now" and "  (so far)" or ""), { stay = r.i })
      if r.share then
        local bits, vs = {}, {}
        for _, k in ipairs(SPLIT) do
          bits[#bits + 1] = format("%s %d%%", k, r.share[k])
          vs[#vs + 1] = format("%d%%", r.all[k])
        end
        add("      split: " .. table.concat(bits, DOT) .. "   (all stays: " .. table.concat(vs, "/") .. ")")
      end
    end
  end
  if which ~= "stays" then
    add("Levels: plan / took / best of any character of the account")
    local rows = PP.LevelRows(p)
    if #rows == 0 then add("  no level yet") end
    for _, r in ipairs(rows) do
      add(format("  %2d to %-2d   plan %-8s took %-8s best %-8s", r.level, r.level + 1, tfmt(r.plan),
        r.took and PP.Fmt(r.took) or "-", r.best and PP.Fmt(r.best) or "-"), { level = r.level })
    end
  end
  return out
end

-- Commands
local function none()
  say("plan: no plan yet (it is made once the route is known)")
end

-- the local the later parts use (PP._)
PP._.none = none
