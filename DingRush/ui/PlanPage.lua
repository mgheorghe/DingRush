-- PlanPage, part 1/5 (#153): the plan record in words, the stays, the prices, the header and the page head.
-- It reads only DingRushLog.plan (Plan.lua writes it; DESIGN-V6.md 8.1 to 8.4); each piece hides itself without a
-- record and never errors on a bad one.
local _, DR = ...

local PP = {}
PP._ = {}
DR.PlanPage = PP

local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, max = math.floor, math.max
local DOT = " \194\183 "

local function say(msg) DR.Print(msg) end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- The usable plan record (at least one stay table), else nil. Format (#77): {v = 1, made, source, key, cur, stays = {{id, map, enter, leave, quests, handins, grinds = {{map, x, y, mob, ml, untilLevel, untilXP}}, sec, done}},
-- eta = {sec, pace, lo, hi}, log = {{t, kind, text}}}; sec is priced s. An Atlas plan (#83) adds eta.xp, eta.gold, tail.
function PP.Record()
  local log = type(DingRushLog) == "table" and DingRushLog or nil
  local p = log and log.plan
  if type(p) ~= "table" or type(p.stays) ~= "table" or type(p.stays[1]) ~= "table" then return nil end
  return p
end

-- The record the window and the page draw from (V6 is the one version: no switch), or nil.
function PP.Active() return PP.Record() end

-- The current stay's index: plan.cur when it names a stay, else the first one not done (else the last).
function PP.Cur(p)
  local n = #p.stays
  local c = tonumber(p.cur)
  if c and c >= 1 and c <= n and type(p.stays[c]) == "table" then return floor(c) end
  for i, s in ipairs(p.stays) do if type(s) == "table" and not s.done then return i end end
  return n
end

-- Words
-- "2 h 50 m", "45 m", "<1 m"; nil for no number
function PP.Fmt(sec)
  sec = tonumber(sec)
  if not sec or sec < 0 then return nil end
  local m = floor(sec / 60 + 0.5)
  if m < 1 then return "<1 m" end
  if m < 60 then return m .. " m" end
  local h, r = floor(m / 60), m % 60
  if r == 0 then return h .. " h" end
  return format("%d h %02d m", h, r)
end
local function hours(h) -- new #115: the one formatter (Plan.Hours: nearest 5 above 100 h)
  local Pl = DR.Plan
  if Pl and Pl.Hours then return Pl.Hours(h) end
  if h >= 10 then return tostring(floor(h + 0.5)) end
  return format("%.1f", h)
end

local zone = DR.ZoneName -- new #115: never "map N"
PP.Zone = zone

local function titleOf(q)
  local name
  if C_QuestLog and C_QuestLog.GetTitleForQuestID then
    local ok, t = pcall(C_QuestLog.GetTitleForQuestID, q)
    if ok and type(t) == "string" and t ~= "" then name = t end
  end
  if not name and DR.Nav and type(DR.Nav.steps) == "table" then
    for _, s in ipairs(DR.Nav.steps) do
      if type(s) == "table" and s.q == q and type(s.name) == "string" and s.name ~= "" then name = s.name break end
    end
  end
  return name or ("quest " .. tostring(q))
end
local function mobName(id)
  local db = _G.NpcDB
  if db and db.Get and id then
    local ok, v = pcall(db.Get, id, "name")
    if ok and type(v) == "string" and v ~= "" then return v end
  end
  return id and ("npc " .. tostring(id)) or "mobs"
end
local function count(t) return type(t) == "table" and #t or 0 end

-- The drift in words: "12 min behind" / "12 min ahead" (eta.drift, seconds, positive = behind the plan's own schedule),
-- nil under 5 minutes (a band ten hours wide makes "2 minutes behind" noise, DESIGN-V6 section 6).
function PP.DriftText(drift)
  drift = tonumber(drift)
  if not drift or math.abs(drift) < 300 then return nil end
  local a = math.abs(drift)
  local m = floor(a / 60 + 0.5)
  return format("%s %s", m < 120 and (m .. " min") or PP.Fmt(a), drift > 0 and "behind" or "ahead")
end

-- #281: the drift shown is Plan.DriftShown's (held hand-ins counted with Plan.K.behindDrift).
function PP.Drift(p)
  local Pl = DR.Plan
  if Pl and Pl.DriftShown then return Pl.DriftShown(p) end
  return type(p) == "table" and type(p.eta) == "table" and p.eta.drift or nil
end

-- The arrival in hours {h, lo, hi, gather, craft} or nil; lo, hi nil without a band. eta.lo/hi: pace factors, hours above 10.
function PP.Arrival(p)
  local e = type(p) == "table" and p.eta
  if type(e) ~= "table" then return nil end
  local sec, pace = tonumber(e.sec), tonumber(e.pace)
  if not sec or sec < 0 or not pace or pace <= 0 then return nil end
  local parts = DR.Plan and DR.Plan.EtaParts and DR.Plan.EtaParts(p)
  local gh, ch = parts and parts.gather or 0, parts and parts.craft or 0
  local a = { h = sec * pace / 3600 + gh + ch, gather = gh, craft = ch }
  local lo, hi = tonumber(e.lo), tonumber(e.hi)
  if lo and hi and lo > 0 and hi >= lo then
    local f = (hi <= 10) and (sec / 3600) or 1
    -- #1430: the band has the number's side hours, and always holds the number
    a.lo, a.hi = math.min(lo * f + gh + ch, a.h), max(hi * f + gh + ch, a.h)
  end
  return a
end

-- The arrival forms, longest first: "60 in ~200 h of play (155 to 240)", "60 in ~200 h of play", "60 in ~200 h";
-- and the hours. nil without a usable eta. A drift of 5 min or more adds a "· 12 min behind" copy of each form, so
-- the caption keeps the drift (the news) before the band.
function PP.Eta(p)
  local a = PP.Arrival(p)
  if not a then return nil end
  local top = GetMaxPlayerLevel and DR.Plain and DR.Plain(GetMaxPlayerLevel())
  if type(top) ~= "number" or top <= 1 then top = 60 end
  local h, gh, ch = a.h, a.gather, a.craft
  local base = format("%d in ~%s h", top, hours(h))
  local long = base .. " of play"
  if a.lo then long = format("%s (%s to %s)", long, hours(a.lo), hours(a.hi)) end
  local forms = { long, base .. " of play", base }
  -- 5 min or more of gathering or crafting (#482): the long form says how much of the hours it is
  local side = {}
  if gh >= 5 / 60 then side[#side + 1] = format("%s h of gathering", hours(gh)) end
  if ch >= 5 / 60 then side[#side + 1] = format("%s h of crafting", hours(ch)) end
  if side[1] then table.insert(forms, 1, long .. ", " .. table.concat(side, ", ")) end
  local d = PP.DriftText(PP.Drift(p))
  if d then
    local all = {}
    for _, f in ipairs(forms) do all[#all + 1] = f; all[#all + 1] = f .. DOT .. d end
    table.sort(all, function(x, y) if #x ~= #y then return #x > #y end return x > y end)
    forms = all
  end
  if DR.Race and DR.Race() then -- #481: the objective on the HUD and the Plan page
    for i, f in ipairs(forms) do forms[i] = "Race: " .. f end
  end
  return forms, h
end

-- The stay after the current one that is not done: its index, or nil (the last stay is current).
function PP.NextStay(p)
  for i = PP.Cur(p) + 1, #p.stays do
    if type(p.stays[i]) == "table" and not p.stays[i].done then return i end
  end
end

-- new #116: the level stay i's row ends at (Plan.StayEnd: the next stay's enter level; the stay's own slack leave level
-- only when it is the last or you are past it), your level for the current stay. -> a level or nil
-- (the current stay is PP.Cur's: plan.cur, else the first stay not done; /dr plan and V6.Record read plan.cur itself)
function PP.StayEnd(p, i)
  local Pl = DR.Plan
  local s = type(p) == "table" and type(p.stays) == "table" and p.stays[i]
  if type(s) ~= "table" then return nil end
  if not (Pl and Pl.StayEnd) then return tonumber(s.leave) end
  return Pl.StayEnd(p, i, (i == PP.Cur(p) and Pl.LevelNow) and Pl.LevelNow() or nil)
end
-- "35.9-38" (sep "-") or "35.9 to 38": the row's levels, or nil without both ends
function PP.Levels(p, i, sep)
  local s = p.stays[i]
  local b = PP.StayEnd(p, i)
  if not (type(s) == "table" and s.enter and b) then return nil end
  return DR.Lv(s.enter) .. (sep or "-") .. DR.Lv(b)
end

-- #396: the next stay whose levels have not already started. One you are already inside (Badlands 41.2 to 42.6 at
-- 42.3) is not "Then"; the first stay that still starts ahead of you is. Nil when every stay ahead has started.
function PP.ThenStay(p)
  if type(p) ~= "table" or type(p.stays) ~= "table" then return nil end
  local lv = DR.Plan and DR.Plan.LevelNow and DR.Plan.LevelNow()
  for i = PP.Cur(p) + 1, #p.stays do
    local s = p.stays[i]
    if type(s) == "table" and not s.done then
      local en = tonumber(s.enter)
      if not (lv and en and lv >= en - 1e-6) then return i end
    end
  end
end

-- "Then: Wetlands (27 to 30) · 4 h 50 m", with its shorter forms and a hover; nil without a next stay.
function PP.ThenRow(p)
  -- A stay already started is skipped while a later one still starts ahead. When every stay ahead has started,
  -- the row is the immediate next stay, as before.
  local i = p and (PP.ThenStay(p) or PP.NextStay(p))
  local s = i and p.stays[i]
  if not s then return nil end
  -- new #115: the hours come from the same re-time as the arrival (eta.left, x the pace), so the stays add up to it
  local e = type(p.eta) == "table" and p.eta or {}
  local own = type(e.left) == "table" and tonumber(e.left[i])
  local z, t = zone(s.map), PP.Fmt(own and own * (tonumber(e.pace) or 1) or s.sec)
  local lvs = PP.Levels(p, i, " to ")
  local lv = lvs and (" (" .. lvs .. ")") or ""
  local text = "Then: " .. z .. lv .. (t and (DOT .. t) or "")
  local forms = { text }
  if t then forms[#forms + 1] = "Then: " .. z .. lv:gsub(" to ", "-") .. DOT .. t:gsub(" ", "") end
  forms[#forms + 1] = "Then: " .. z .. lv
  forms[#forms + 1] = "Then: " .. z
  local tip = { { title = "Then: " .. z } }
  if lvs then tip[#tip + 1] = { "Levels", lvs } end
  if t then tip[#tip + 1] = { "Time", t } end
  tip[#tip + 1] = { "Hand-ins", tostring(count(s.handins)) }
  local c = p.stays[PP.Cur(p)]
  if type(c) == "table" and c.leave and PP.Cur(p) ~= i then
    -- (the plan moves on at the next stay's enter level: the same level the new-stay line says)
    local upto = PP.StayEnd(p, PP.Cur(p)) or c.leave
    tip[#tip + 1] = { "This stay ends", format("%s, at level %s", zone(c.map), DR.Lv(upto)) }
  end
  local L = PP.Ledger and PP.Ledger(p, i)
  if L and L.ver then tip[#tip + 1] = { "Verified", PP.VerText(L.ver) } end
  -- (#202: the gathering worth taking before the plan's next stop, which comes before stay cur + 1)
  local G = i == (tonumber(p.cur) or 0) + 1 and DR.Gather
  for _, o in ipairs(G and G.StopReady and G.StopReady() or {}) do tip[#tip + 1] = { "Arrive ready", o.line } end
  local need = DR.Plan and DR.Plan.GatherNeedText and DR.Plan.GatherNeedText(p, i) -- (#202: its nodes' skill)
  if need then tip[#tip + 1] = { "Its nodes need", need } end
  tip[#tip + 1] = { "Stay", tostring(i) .. " of " .. #p.stays .. " (/dr plan " .. i .. ")" }
  return text, forms, tip, i
end

-- new #115: a NEXT preview row for stay i ("Soon: Wetlands (27 to 30)"), the stay after the one you are in; nil when none.
function PP.PreviewRow(p, i)
  local s = p and type(p.stays) == "table" and p.stays[i]
  if type(s) ~= "table" then return nil end
  local lvs = PP.Levels(p, i, " to ")
  local text = "Soon: " .. zone(s.map) .. (lvs and (" (" .. lvs .. ")") or "")
  return text, { text, "Soon: " .. zone(s.map) }
end

-- Time left in the current stay, in priced seconds: eta.sec less the later stays that are not done.
function PP.TimeLeft(p, cur)
  local e = type(p.eta) == "table" and tonumber(p.eta.sec)
  local s = p.stays[cur]
  if not (e and type(s) == "table" and tonumber(s.sec)) then return nil end
  -- new #115: the re-time's own seconds for the stay (eta.left), not the arrival less the later stays' prices: those
  -- sum to more than the arrival once the plan is re-priced, and the time left would read 0
  local own = type(p.eta.left) == "table" and tonumber(p.eta.left[cur])
  if own then return max(0, math.min(tonumber(s.sec), own)) end
  local later = 0
  for i = cur + 1, #p.stays do
    local o = p.stays[i]
    if type(o) == "table" and not o.done then later = later + (tonumber(o.sec) or 0) end
  end
  return max(0, math.min(tonumber(s.sec), e - later))
end

-- The stays as lines
-- One stay's line: {mark, levels, zone, status, time, handins, ver}, all strings (status "done", "YOU ARE HERE" or "";
-- #266: ver "82% verified", the record's verified share of the stay's seconds, or nil).
function PP.Stay(p, i)
  local s = p.stays[i]
  if type(s) ~= "table" then return nil end
  local cur = PP.Cur(p)
  local status = s.done and "done" or (i == cur and "YOU ARE HERE" or "")
  local t = PP.Fmt(s.sec)
  if i == cur and not s.done then
    local left = PP.TimeLeft(p, i)
    if left and t then t = format("%s left of %s", PP.Fmt(left), t) end
  end
  return { mark = s.done and "x" or (i == cur and ">" or " "), n = i,
    levels = PP.Levels(p, i) or "?", ends = PP.StayEnd(p, i),
    zone = zone(s.map), status = status, time = t or "?", handins = count(s.handins),
    ver = tonumber(s.ver) and s.ver >= 0 and s.ver <= 1 and format("%d%% verified", floor(s.ver * 100 + 0.5)) or nil,
    was = type(s.chosen) == "table" and s.chosen.was ~= nil and zone(s.chosen.was) or nil } -- (new #182: your swap)
end
local function stayText(r)
  return format("%2d. [%s] %-7s %s%s%s  %s%s%s", r.n, r.mark, r.levels, r.zone,
    r.was and (DOT .. "your choice (was " .. r.was .. ")") or "",
    r.status ~= "" and ("  <- " .. r.status) or "", r.time, r.ver and (DOT .. r.ver) or "",
    r.handins > 0 and (DOT .. r.handins .. (r.handins == 1 and " hand-in" or " hand-ins")) or "")
end

-- new #83: the prices the record holds: "XP at the end of stay 12 (level 27.5): more saves ~0.21 s an XP, less costs
-- ~0.25 s" and "Gold: ~0.090 s a copper (the floor)", or nil each.
function PP.XPText(p)
  local x = type(p) == "table" and type(p.eta) == "table" and p.eta.xp
  if type(x) ~= "table" or not (tonumber(x.bid) and tonumber(x.ask)) then return nil end
  return format("XP at the end of stay %s (level %s): more saves ~%.2f s an XP, less costs ~%.2f s", tostring(x.stay),
    tostring(x.at), tonumber(x.bid), tonumber(x.ask))
end
-- #388: "this reward saves about N minutes to 60" for a gear pick, or nil under half a minute.
function PP.GearSaveText(sec, name)
  sec = tonumber(sec)
  if not sec or sec < 30 then return nil end
  local n = max(1, floor(sec / 60 + 0.5))
  local line = format("this reward saves about %d %s to 60", n, n == 1 and "minute" or "minutes")
  if type(name) == "string" and name ~= "" then return name .. ": " .. line end
  return line
end

-- The plan's gear picks, best saving first, at most three. p.gear = {{name, sec}}.
function PP.GearLines(p)
  local g = type(p) == "table" and p.gear
  if type(g) ~= "table" then return nil end
  local rows = {}
  for _, c in ipairs(g) do
    if type(c) == "table" then
      local t = PP.GearSaveText(c.sec, c.name)
      if t then rows[#rows + 1] = { text = t, sec = tonumber(c.sec) or 0 } end
    end
  end
  if #rows == 0 then return nil end
  table.sort(rows, function(a, b) return a.sec > b.sec end)
  local out = {}
  for i = 1, math.min(3, #rows) do out[i] = rows[i].text end
  return out
end

function PP.GoldText(p)
  local g = type(p) == "table" and type(p.eta) == "table" and p.eta.gold
  if type(g) ~= "table" or not tonumber(g.sec) then return nil end
  return format("Gold: ~%.3f s a copper (%s)", tonumber(g.sec), g.from == "budget" and "your planner route's budget"
    or "the floor")
end

-- #262: the prices the readers use now (Plan.PricesInUse), one line for XP and one for gold: "XP in use: ~0.21 s an
-- XP, the plan's bid (the router); ~0.12 s, the level's usual rate (XP food)". nil each without the one price.
PP.PRICE_WHO = { router = "the router", side = "the slow and grey gates", buff = "XP food", nodes = "town stops and buys",
  craft = "crafting", offers = "gathering and fishing loot", buys = "training and repairs", room = "bag room" }
PP.PRICE_FROM = { tail = "the plan's tail", plan = "the plan's", grind = "the grind (no plan)",
  level = "the level's usual rate", route = "the line's rate", budget = "the plan's price of gold",
  floor = "the plan's floor", time = "your time's value" }
local function inUse(rows, unit, digits)
  local Pl = DR.Plan
  local parts = {}
  for _, g in ipairs(Pl.PriceGroups(rows, digits)) do
    local who = {}
    for _, w in ipairs(g.whos) do who[#who + 1] = PP.PRICE_WHO[w] or w end
    parts[#parts + 1] = format("~%." .. digits .. "f s %s, %s (%s)", g.sec, unit, PP.PRICE_FROM[g.from] or tostring(g.from),
      table.concat(who, ", "))
  end
  return #parts > 0 and table.concat(parts, "; ") or nil
end
function PP.InUseText()
  local Pl = DR.Plan
  if not (Pl and Pl.PricesInUse and Pl.PriceGroups) then return nil end
  local ok, u = pcall(Pl.PricesInUse)
  if not (ok and type(u) == "table") then return nil end
  local x, g = inUse(u.xp, "an XP", 2), inUse(u.gold, "a copper", 3)
  return x and ("XP in use: " .. x) or nil, g and ("Gold in use: " .. g) or nil
end

-- new #88: the tools' lines (plan.tools, Plan.lua's section "tools"): {text, tool = id} each, a head first; nil when
-- the record has none (a route's plan: no numbers to price them with).
function PP.ToolLines(p)
  local tl = type(p) == "table" and type(p.tools) == "table" and type(p.tools.list) == "table" and p.tools.list
  local Pl = DR.Plan
  if not (tl and Pl and Pl.ToolText) then return nil end
  local out = { { text = "Tools (click one to turn it off or on)", tip = "Each tool is priced by two re-times of the "
    .. "plan, with it and without it, less what it costs." } }
  for _, id in ipairs(Pl.TOOLS or {}) do
    local okT, line = pcall(Pl.ToolText, tl[id])
    if okT and line then out[#out + 1] = { text = "  " .. line, tool = id, short = "  " .. PP.ToolShort(tl[id]), tip = line } end
  end
  local okF, fund = pcall(Pl.FundText, p) -- #185
  if okF and fund then out[#out + 1] = { text = "  " .. fund, tip = fund } end
  return out
end
-- #116: a tool on the page in a few words, "Mount: in the plan, saves ~9 h net" (Plan.ToolText in the hover)
function PP.ToolShort(t)
  local name = (DR.Plan and DR.Plan.TOOL_NAME or {})[t.id] or tostring(t.id)
  if t.why then return name .. ": " .. tostring(t.why) end
  local state = t.on and "in the plan" or (t.pays and (t.refused and "off by you, it pays" or "off, it pays") or "not worth it")
  local net = tonumber(t.payback)
  if net and net >= 60 then state = state .. ", saves ~" .. PP.Fmt(net) .. " net" end
  return name .. ": " .. state
end

-- A tool's line clicked: its advice key blocked for good (the X of new #106), or the block lifted; the tool's on/off
-- kept in plan.tools at once (the payback is priced again at the next level).
function PP.ToolToggle(id)
  local Pl = DR.Plan
  local key = Pl and Pl.TOOL_KEY and Pl.TOOL_KEY[id]
  if not key then return nil end
  key = "step:" .. key
  local blocked = DR.AdviceBlocked and DR.AdviceBlocked(key)
  if blocked then
    if DR.AdviceReset then DR:AdviceReset(key) end
  elseif DR.AdviceBlock then
    DR:AdviceBlock(key, "tool")
  end
  local rec = PP.Record()
  if rec and Pl.ToolRecheck then Pl.ToolRecheck(rec) end
  if PP.Dirty then PP.Dirty() end -- new #116: the page's next check redraws (a toggle from chat too)
  return not blocked
end

-- /dr plan tail [n]: the tail table of the next n stays (5): the hours to 60 from each one's end, arriving with 20 %
-- and 10 % of a level less, as planned, 10 % and 20 % more. -> lines, or nil when the record has no tail table
function PP.TailLines(p, n)
  if type(p) ~= "table" or type(p.tail) ~= "table" then return nil end
  n = tonumber(n) or 5
  local out = { "tail: hours to 60 from each stay's end, arriving with -20 % | -10 % | as planned | +10 % | +20 % of "
    .. "a level's XP" }
  for i = PP.Cur(p), #p.stays do
    if #out > n then break end
    local t, s = p.tail[i], p.stays[i]
    if type(t) == "table" and #t == 5 and type(s) == "table" and not s.done then
      local h = {}
      for k = 1, 5 do h[k] = format("%.1f", (tonumber(t[k]) or 0) / 3600) end
      out[#out + 1] = format("%2d. %s, ends at %s: %s", i, zone(s.map), DR.Lv(s.leave), table.concat(h, " | "))
    end
  end
  if #out == 1 then return nil end
  local x = PP.XPText(p)
  if x then out[#out + 1] = x end
  return out
end

-- The header lines: the arrival and what the times are.
function PP.Header(p)
  local forms = PP.Eta(p)
  local out = {}
  out[1] = forms and forms[1] or "no arrival time yet"
  out[2] = format("%d stays, stay %d now; times are the model's priced time, the arrival is that x the pace", #p.stays,
    PP.Cur(p))
  local e = type(p.eta) == "table" and p.eta
  if e and tonumber(e.pace) then out[2] = out[2] .. format(" (x%.2f)", tonumber(e.pace)) end
  -- new #83: an Atlas plan: its own time, and the XP and gold prices the record holds
  local a = type(p.atlas) == "table" and p.atlas
  if a and a.arith and tonumber(a.eta0) then
    out[#out + 1] = format("the Atlas's plan: %s h from level %s; re-timed from where you are",
      DR.Plan.Hours(a.eta0 / 3600), DR.Lv(a.L0 or 1))
  end
  local x, g = PP.XPText(p), PP.GoldText(p)
  if x then out[#out + 1] = x end
  if g then out[#out + 1] = g end
  for _, l in ipairs(PP.GearLines(p) or {}) do out[#out + 1] = l end -- #388
  local ux, ug = PP.InUseText()
  if ux then out[#out + 1] = ux end
  if ug then out[#out + 1] = ug end
  for _, gl in ipairs(DR.Plan and DR.Plan.GatherGoals and DR.Plan.GatherGoals(p) or {}) do out[#out + 1] = "goal: " .. gl.text end -- (#202)
  for _, gl in ipairs(DR.Plan and DR.Plan.CraftGoals and DR.Plan.CraftGoals(p) or {}) do out[#out + 1] = "goal: " .. gl.text end -- (#482)
  local MK = DR.Market
  for _, l in ipairs(MK and MK.BuyLines and MK.BuyLines() or {}) do out[#out + 1] = "buy: " .. l end -- (#483)
  return out
end

-- #597: what the Atlas guide assumed (the plugin's asm), in one line for the Plan page; nil without it (an old plan)
function PP.AssumeLine(p)
  local a = type(p) == "table" and type(p.atlas) == "table" and p.atlas
  local m = a and type(a.asm) == "table" and a.asm
  if not m then return nil end
  local d = tostring(tonumber(m.day) or "")
  local day = #d == 8 and (d:sub(1, 4) .. "-" .. d:sub(5, 6) .. "-" .. d:sub(7, 8)) or "on an unknown day"
  local cls = tostring(a.class or p.class or "")
  local who = cls ~= "" and (cls:sub(1, 1) .. cls:sub(2):lower()) or "your class"
  if type(m.spec) == "string" then who = m.spec .. " " .. who end
  local bits = { format("Guide built %s for %s %s", day, who:find("^[AEIOU]") and "an" or "a", who),
    (type(m.gear) == "string" and m.gear or "typical") .. " gear",
    (tonumber(m.rested) or 0) > 0 and "rested XP" or "no rested XP",
    m.duo and format("a duo %d levels apart", m.duo) or m.party and format("a party of %d", m.party) or "solo" }
  if tonumber(m.mount) then bits[#bits + 1] = "a mount at " .. m.mount end
  if m.dg then bits[#bits + 1] = "with dungeons" end
  local v = type(m.v) == "table" and #m.v >= 3 and format(" (DingRush %s)", table.concat(m.v, ".")) or ""
  return table.concat(bits, ", ") .. v
end

-- #116: the Plan page's header in plain words (the mock-up's): the arrival; where you are and when the plan leaves;
-- the next stay; what 1,000 XP and a gold are worth now; the Atlas plan's own time and the stay count. /dr plan keeps
-- PP.Header (the model's terms).
function PP.PageHead(p)
  local forms = PP.Eta(p)
  local out = { forms and forms[1] or "No arrival time yet" }
  local duo = DR.Duo and DR.Duo.Line(p) -- #188: whom the plan is for (nil: the duo is off)
  if duo then out[#out + 1] = duo end
  local cur, e = PP.Cur(p), type(p.eta) == "table" and p.eta or {}
  local s = p.stays[cur]
  if type(s) == "table" and not s.done then
    local Pl = DR.Plan
    local lv = Pl and Pl.LevelNow and Pl.LevelNow() or (UnitLevel and UnitLevel("player"))
    local ends = PP.StayEnd(p, cur)
    local left = PP.TimeLeft(p, cur)
    local t = left and PP.Fmt(left * (tonumber(e.pace) or 1))
    out[#out + 1] = format("You are %sin %s%s", tonumber(lv) and ("level " .. DR.Lv(floor(lv)) .. " ") or "", zone(s.map),
      ends and format("; the plan leaves it at level %s%s", DR.Lv(ends), t and (", in about " .. t) or "") or "")
  end
  local nxt = PP.ThenRow(p)
  if nxt then out[#out + 1] = nxt end
  local x = type(e.xp) == "table" and tonumber(e.xp.bid)
  local g = type(e.gold) == "table" and tonumber(e.gold.sec)
  local worth = {}
  if x and x > 0 then worth[#worth + 1] = "1,000 XP = ~" .. PP.Fmt(x * 1000) end
  if g and g > 0 then worth[#worth + 1] = "1 gold = ~" .. PP.Fmt(g * 10000) end
  if #worth > 0 then out[#out + 1] = "Worth now: " .. table.concat(worth, DOT) end
  for _, l in ipairs(PP.GearLines(p) or {}) do out[#out + 1] = l end -- #388
  local a = type(p.atlas) == "table" and p.atlas
  local n = format("%d of %d", cur, #p.stays)
  if a and a.arith and tonumber(a.eta0) then
    out[#out + 1] = format("The Atlas plan: ~%s h from level %s, re-timed from where you are%sstay %s",
      DR.Plan.Hours(a.eta0 / 3600), DR.Lv(a.L0 or 1), DOT, n)
  else
    out[#out + 1] = "Stay " .. n
  end
  local asm = PP.AssumeLine(p)
  if asm then out[#out + 1] = asm end
  return out
end


-- the locals the later parts use (PP._)
PP._.DOT, PP._.say, PP._.hours, PP._.zone, PP._.titleOf = DOT, say, hours, zone, titleOf
PP._.mobName, PP._.count, PP._.stayText = mobName, count, stayText
