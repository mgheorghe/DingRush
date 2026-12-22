-- PlanPage, part 3/5 (#153): the verified share, the ledger view, the pins (new #84) and the plan commands.
local _, DR = ...
local PP = DR.PlanPage
local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor = math.floor
-- #153: the earlier parts' locals (PP._)
local DOT, say, zone, titleOf, stayText, none = PP._.DOT, PP._.say, PP._.zone, PP._.titleOf, PP._.stayText, PP._.none
-- The verified share, the ledger view and the pins (new #84)
-- The page shows what the plan record holds and labels what it derives; it computes no seconds, XP or share.
local VERDICTS = { "plan", "reserve", "skip", "locked", "unverified", "done" }
local VLABEL = { plan = "in plan", reserve = "reserve", skip = "skip", locked = "locked", unverified = "unverified", done = "done" }
local VKNOWN = {}
for _, v in ipairs(VERDICTS) do VKNOWN[v] = true end
local PINS = { "next", "never", "smaller", "larger" }
local PINTEXT = { next = "this zone next", never = "never this zone", smaller = "smaller", larger = "larger" }
local PINNOTE = "applied at the next re-plan, and again on a rebuilt plan: never for good, the others once"
PP.PINS, PP.PINTEXT, PP.PINNOTE = PINS, PINTEXT, PINNOTE

local function qdb(q, field)
  local D = DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  if ok then return v end
end
local function turnedIn(q)
  local N = DR.Nav
  local ok, v = pcall(function() return N and N.TurnedIn and N.TurnedIn(q) end)
  return ok and v or false
end

-- The catalogue's unverified quests, every quest it holds and its estimates' seconds: {uv = {[q]=true}, known = {[q]=true},
-- est = {[q] = s}} or nil without a catalogue (no hubs plugin loaded). Kept until the catalogue object changes.
local catCache
function PP.Catalogue(p)
  local H = DR.Hubs
  if not (H and H.Catalogue) then return nil end
  local faction = type(p) == "table" and p.faction
  if not faction and UnitFactionGroup then
    local ok, f = pcall(UnitFactionGroup, "player")
    faction = ok and f or nil
  end
  local ok, c = pcall(H.Catalogue, faction == "Horde" and "Horde" or "Alliance")
  if not (ok and type(c) == "table" and type(c.blocks) == "table") then return nil end
  if catCache and catCache.c == c then return catCache end
  local uv, known = {}, {}
  for _, b in pairs(c.blocks) do
    if type(b) == "table" and type(b.q) == "table" then
      for _, q in ipairs(b.q) do known[q] = true end
      for _, i in ipairs(type(b.uv) == "table" and b.uv or {}) do
        local q = b.q[tonumber(i)]
        if q then uv[q] = true end
      end
    end
  end
  catCache = { c = c, uv = uv, known = known, est = type(c.est) == "table" and c.est or {} }
  return catCache
end

local function ledgerEntry(s, q)
  local L = type(s.ledger) == "table" and s.ledger or nil
  local e = L and (L[q] or L[tostring(q)])
  if type(e) == "table" and VKNOWN[e.verdict] then return e end
end

-- #187: a dungeon stage's facts for the page (code: its number, else key; dq: its quests; dg: the plan's stage record, #214): {key, name, quests, clear (min), runs (measured runs; 0: ESTIMATE), wait (min: your role's,
-- Plan.DungeonCtx, else the dps prior, your learned factor in), role, waitN (your searches), walk, talk (s), pin (the entrance is the map pin), alt (s the plan without dungeons spends on its levels);
-- #294: es (the entrance's source), inside (s to the portal from the outer door or the shore), swim, risk (s, the other side's land), need (quests it needs first)} or nil
function PP.DungeonFacts(code, key, dq, dg)
  local Pl, M, D = DR.Plan, DR.Model, DR.Dungeon
  local e
  if Pl and Pl.DungeonKey and tonumber(code) then key, e = Pl.DungeonKey(code) end
  if not e and key and D and D.Find then e = D.Find(key) end
  if not key then return nil end
  e = type(e) == "table" and e or { key = key }
  local DK = M and M.DUNGEON
  local m = DK and DK.MEASURED and DK.MEASURED[key]
  local clear = M and M.DungeonClear and M.DungeonClear(e) or tonumber(e.clear)
  local learn = type(DingRushDB) == "table" and type(DingRushDB.dungeonLearn) == "table" and DingRushDB.dungeonLearn or {}
  local w = type(learn.wait) == "table" and learn.wait or nil
  local ctx = Pl and Pl.DungeonCtx and Pl.DungeonCtx()
  local wait = ctx and ctx.wait or (DK and DK.WAIT and DK.WAIT.dps and DK.WAIT.dps * (M.DungeonFactor and M.DungeonFactor(w) or 1))
  dg = type(dg) == "table" and dg or {}
  return { key = key, name = e.name or key, quests = type(dq) == "table" and dq or {}, clear = clear,
    runs = m and tonumber(m.n) or 0, wait = wait, role = ctx and ctx.role or "dps", waitN = w and tonumber(w.n) or 0,
    walk = tonumber(dg.walk), talk = tonumber(dg.talk), pin = dg.pin == 1 or dg.pin == true, alt = tonumber(dg.alt),
    es = tonumber(dg.es), inside = tonumber(dg.inside), swim = dg.swim == 1 or dg.swim == true, risk = tonumber(dg.risk),
    trip = tonumber(dg.trip), cap = (dg.cap == 1 or dg.cap == true) or nil,
    hrisk = (tonumber(dg.trip) or dg.cap) and M and M.HostileRisk
      and M.HostileRisk(dg.trip, dg.cap, tonumber(dg.lo) or 1, dg.plv, DR.PvPRealm and DR.PvPRealm() or nil) or nil, need = type(dg.need) == "table" and dg.need or nil }
end
-- #294: the words for dg.es (tools/atlas_dungeons.py ES)
PP.ES_WORDS = { "recorded in play", "two sources agree", "one source, ESTIMATE" }
PP.ES_SHORT = { "recorded", "2 sources", "1 source" }
-- "clear ~25 min (measured, 3 runs), group ~20 min as dps (ESTIMATE), givers ~6 min"
function PP.DungeonPriceText(f)
  if type(f) ~= "table" then return nil end
  local function mins(x) return format("~%d min", floor((tonumber(x) or 0) + 0.5)) end
  local c = f.clear and ("clear " .. mins(f.clear) .. (f.runs > 0 and format(" (measured, %d run%s)", f.runs,
    f.runs == 1 and "" or "s") or " (ESTIMATE)")) or "clear unknown"
  local w = f.wait and ("group " .. mins(f.wait) .. " as " .. tostring(f.role or "dps")
    .. (f.waitN > 0 and " (your searches)" or " (ESTIMATE)")) or nil
  local g = f.walk and ("givers " .. mins((f.walk + (f.talk or 0)) / 60) .. " (ESTIMATE)") or nil
  local out = w and (c .. ", " .. w) or c
  if g then out = out .. ", " .. g end
  if f.inside and f.inside > 0 then out = out .. ", " .. (f.swim and "swim " or "walk inside ") .. mins(f.inside / 60) end
  if f.trip or f.cap then -- #478: the way across their land and its risk, each in minutes
    out = out .. ", the other side's land: trip " .. mins((f.trip or 0) / 60) .. " each way, risk "
      .. mins((f.hrisk or f.risk or 0) / 60) .. " (ESTIMATE)"
  elseif f.risk and f.risk > 0 then out = out .. ", the other side's land " .. mins(f.risk / 60) .. " (ESTIMATE)" end
  if f.es then out = out .. "; entrance: " .. (PP.ES_WORDS[f.es] or "the world copy")
  elseif f.pin then out = out .. "; entrance: the map pin" end
  if f.need and #f.need > 0 then
    out = out .. format("; its key's chain first (%d quest%s)", #f.need, #f.need == 1 and "" or "s")
  end
  return out
end
-- #214: why the search took the run: "Why: ~70 min for these levels; the plan without dungeons ~92 min" (sec: the
-- stage's seconds), or nil without the record's alt
function PP.DungeonWhyText(f, sec)
  if type(f) ~= "table" or not f.alt or not tonumber(sec) then return nil end
  local function mins(x) return format("~%d min", floor(x / 60 + 0.5)) end
  return format("Why: %s for these levels; the plan without dungeons %s", mins(tonumber(sec)), mins(f.alt))
end

-- The quests a stay's ledger is about, in order: its quests, a dungeon stage's (dq, #187), then the ledger's others
-- (reserve, skip) by ID.
local function ledgerQuests(s)
  local out, seen = {}, {}
  for _, key in ipairs({ "quests", "dq" }) do
    for _, q in ipairs(type(s[key]) == "table" and s[key] or {}) do
      if not seen[q] then seen[q] = true; out[#out + 1] = q end
    end
  end
  local extra = {}
  for k, e in pairs(type(s.ledger) == "table" and s.ledger or {}) do
    local q = tonumber(k)
    if q and not seen[q] and type(e) == "table" and VKNOWN[e.verdict] then seen[q] = true; extra[#extra + 1] = q end
  end
  table.sort(extra)
  for _, q in ipairs(extra) do out[#out + 1] = q end
  return out
end

-- The quests the plan holds up to and including stay i (quests, accepts and hand-ins): a prerequisite in them is met by the plan.
local function planned(p, i)
  local set = {}
  for k = 1, i do
    local s = p.stays[k]
    if type(s) == "table" then
      for _, key in ipairs({ "quests", "accepts", "handins" }) do
        for _, q in ipairs(type(s[key]) == "table" and s[key] or {}) do set[q] = true end
      end
    end
  end
  return set
end

-- Derived verdict of quest q in stay s: verdict, why (a short reason), known (the data knows the quest); no seconds.
local function derive(p, i, s, q, set, cat)
  if turnedIn(q) then return "done", nil, true end
  local rl = tonumber(qdb(q, "requiredLevel"))
  local leaveL = tonumber(s.leave)
  if rl and leaveL and rl > leaveL then return "locked", "required level above this stay's levels", true end
  local function met(x) return turnedIn(x) or set[x] end
  local p1, pg = qdb(q, "preQuestSingle"), qdb(q, "preQuestGroup")
  if type(p1) == "table" and #p1 > 0 then
    local ok = false
    for _, x in ipairs(p1) do if met(x) then ok = true break end end
    if not ok then return "locked", "a prerequisite is not in the plan", true end
  end
  for _, x in ipairs(type(pg) == "table" and pg or {}) do
    if not met(x) then return "locked", "a prerequisite is not in the plan", true end
  end
  if cat and cat.uv[q] then return "unverified", "estimated objective or no required level", true end
  if cat and cat.known[q] then return "plan", nil, true end
  if rl == nil and qdb(q, "name") ~= nil then return "unverified", "no required level in the quest data", true end
  return "plan", nil, rl ~= nil
end

-- One stay's ledger: {from = "record" | "derived" | "mixed", items = {{q, verdict, sec, xp, why, known}...}, by =
-- {[verdict] = {items}}, counts, ver = {share, from = "record"} or nil}. Per quest the record's stays[i].ledger[q]
-- ({verdict, sec, xp}) wins, else derive; the share is only the record's stays[i].ver (0 to 1, SPEC.md 6).
function PP.Ledger(p, i)
  local s = type(p) == "table" and p.stays and p.stays[i]
  if type(s) ~= "table" then return nil end
  local set, cat = planned(p, i), PP.Catalogue(p)
  local out = { items = {}, by = {}, counts = {} }
  local nRec, nDer = 0, 0
  local dg = {}
  for _, q in ipairs(type(s.dq) == "table" and s.dq or {}) do dg[q] = true end
  for _, q in ipairs(ledgerQuests(s)) do
    local e = ledgerEntry(s, q)
    local it
    if e then
      nRec = nRec + 1
      it = { q = q, verdict = e.verdict, sec = tonumber(e.sec), xp = tonumber(e.xp), known = true, rec = true }
    else
      nDer = nDer + 1
      local v, why, known, sec = derive(p, i, s, q, set, cat)
      it = { q = q, verdict = v, why = why, known = known, sec = sec }
    end
    it.dg = dg[q] -- (#187: taken in the stay's dungeon run)
    out.items[#out.items + 1] = it
    out.by[it.verdict] = out.by[it.verdict] or {}
    table.insert(out.by[it.verdict], it)
    out.counts[it.verdict] = (out.counts[it.verdict] or 0) + 1
  end
  out.from = (nRec > 0 and nDer > 0) and "mixed" or (nRec > 0 and "record" or "derived")
  -- the verified share: the record's (0 to 1) or none; nothing is computed here
  local v = tonumber(s.ver)
  if v and v >= 0 and v <= 1 then out.ver = { share = v, from = "record" } end
  return out
end

-- "82% verified (the plan record's)"; nil without the record's share
function PP.VerText(ver)
  if not ver then return nil end
  return format("%d%% verified (the plan record's)", floor(ver.share * 100 + 0.5))
end
PP.VerShort = function(ver) return ver and format("%d%% verified", floor(ver.share * 100 + 0.5)) or nil end
PP.NOVER = "verified share: not in the plan record yet"
PP.NOCOST = "cost: not in the plan record yet"

local function itemText(it)
  local bits = {}
  if it.sec then bits[#bits + 1] = PP.Fmt(it.sec) end
  if it.xp then bits[#bits + 1] = format("%d XP", floor(it.xp + 0.5)) end
  if it.why and it.verdict ~= "plan" then bits[#bits + 1] = it.why end
  if it.dg then bits[#bits + 1] = "dungeon" end
  return titleOf(it.q) .. (#bits > 0 and (" (" .. table.concat(bits, ", ") .. ")") or "")
end

-- A stay's ledger as lines {text, head}: the heading with its verified share, then a line per verdict with its count, the
-- seconds and XP when the record holds them for all of its quests, and (full) the quests.
function PP.LedgerLines(p, i, full)
  local L = PP.Ledger(p, i)
  if not L then return {} end
  local r = PP.Stay(p, i)
  local out = {}
  local src = L.from == "record" and "verdicts from the plan record" or (L.from == "mixed" and "verdicts from the plan record and derived here (derived ones: names and reasons only)"
    or "derived verdicts (no ledger in the plan record yet): names and reasons only, no times or XP")
  out[1] = { text = format("%d. %s %s%s%s  %s", i, r.zone, r.levels, DOT, r.time, PP.VerShort(L.ver) or PP.NOVER), head = true }
  local s = p.stays[i]
  local a = s.dungeon and PP.DungeonStage and PP.DungeonStage(p, i)
  local f = s.dungeon and PP.DungeonFacts(s.dungeon, nil, s.dq, a and a.dg)
  if f then -- (#187: one run of the dungeon with its quests; #214: why the search took it)
    out[#out + 1] = { text = format("   Dungeon %s: one run, %d quests; %s", f.name, #f.quests, PP.DungeonPriceText(f)) }
    local why = PP.DungeonWhyText(f, a and a.sec)
    if why then out[#out + 1] = { text = "   " .. why } end
  end
  if #L.items == 0 then out[#out + 1] = { text = "   no quests in this stay" } return out end
  out[#out + 1] = { text = "   " .. src }
  for _, v in ipairs(VERDICTS) do
    local list = L.by[v]
    if list then
      local sec, xp, allSec, allXp = 0, 0, true, true
      for _, it in ipairs(list) do
        if it.sec then sec = sec + it.sec else allSec = false end
        if it.xp then xp = xp + it.xp else allXp = false end
      end
      local bits = { tostring(#list) }
      if allSec then bits[#bits + 1] = PP.Fmt(sec) end
      if allXp then bits[#bits + 1] = format("%d XP", floor(xp + 0.5)) end
      local head = format("   %-10s (%s)", VLABEL[v], table.concat(bits, ", "))
      if full then
        local names = {}
        for _, it in ipairs(list) do names[#names + 1] = itemText(it) end
        head = head .. ": " .. table.concat(names, ", ")
      end
      out[#out + 1] = { text = head }
    end
  end
  return out
end

-- The stays a word picks: a number (the stay), else the stays whose zone name holds the word (any case).
function PP.Pick(p, word)
  word = tostring(word or ""):match("^%s*(.-)%s*$")
  local out = {}
  if word == "" then return out end
  local n = tonumber(word)
  if n then if p.stays[floor(n)] then out[1] = floor(n) end return out end
  local w = word:lower()
  for i, s in ipairs(p.stays) do
    if type(s) == "table" and zone(s.map):lower():find(w, 1, true) then out[#out + 1] = i end
  end
  return out
end

-- /dr ledger [zone | n]: the current stay in full and the other stays not done in a line each; a zone or a number,
-- those stays in full (done ones too).
function PP.LedgerCommand(rest)
  local p = PP.Active()
  if not p then none() return end
  local word = tostring(rest or ""):match("^%s*(.-)%s*$")
  say("ledger: each stay's quests by verdict (in plan, reserve, skip, locked, unverified, done); numbers are the plan record's")
  if word ~= "" then
    local picked = PP.Pick(p, word)
    if #picked == 0 then say(format("ledger: no stay matches \"%s\" (a zone name or a stay number 1 to %d)", word, #p.stays)) return end
    for _, i in ipairs(picked) do for _, l in ipairs(PP.LedgerLines(p, i, true)) do say(l.text) end end
    return
  end
  local cur = PP.Cur(p)
  for i = 1, #p.stays do
    local s = p.stays[i]
    if type(s) == "table" and (i == cur or not s.done) then
      for _, l in ipairs(PP.LedgerLines(p, i, i == cur)) do say(l.text) end
    end
  end
  say("/dr ledger <zone> opens another stay's quests")
end

-- Pins: the player's wishes, stored for the planner (the plan is not changed here: Plan.Ladder applies them, #87)
-- The minutes pin `kind` on zone `map` costs per the record (plan.costs[map][kind], else a stay's costs[kind];
-- negative: it saves), or nil.
function PP.PinCost(p, map, kind)
  local c = type(p.costs) == "table" and (p.costs[map] or p.costs[tostring(map)])
  local v = type(c) == "table" and tonumber(c[kind])
  if v then return v end
  for _, s in ipairs(p.stays) do
    if type(s) == "table" and s.map == map and type(s.costs) == "table" and tonumber(s.costs[kind]) then return tonumber(s.costs[kind]) end
  end
end
-- "+12 m", "-1 h 05 m", "0 m"; nil for no number
local function minutes(m)
  m = tonumber(m)
  if not m then return nil end
  local a = floor(math.abs(m) + 0.5)
  if a == 0 then return "0 m" end
  return (m < 0 and "-" or "+") .. (a < 60 and (a .. " m") or PP.Fmt(a * 60))
end
PP.Minutes = minutes

-- The stored wishes: plan.pins = {{kind, map, zone, t, cost (the record's at the time), applied}}, restored from
-- DingRushLog.planPins for a rebuilt record. Plan.Ladder applies them at the next re-plan and on a rebuilt plan (#87,
-- #795): "never" for good, the others once (applied: the played seconds); a route's plan takes only never and next.
function PP.Pins(p)
  p = p or PP.Record()
  if not p then return {} end
  if type(p.pins) ~= "table" then
    local keep = type(DingRushLog) == "table" and DingRushLog.planPins
    p.pins = type(keep) == "table" and keep or {}
  end
  -- #795: the live plan's list is the kept one (a reload splits the two copies), so applied marks survive a rebuild
  if type(DingRushLog) == "table" and DingRushLog.plan == p then DingRushLog.planPins = p.pins end
  return p.pins
end
function PP.PinOn(p, kind, map)
  for _, w in ipairs(PP.Pins(p)) do if w.kind == kind and w.map == map then return true end end
  return false
end
-- The kind a pin on the same zone replaces.
local CLASH = { next = "never", never = "next", smaller = "larger", larger = "smaller" }
-- Set (on) or remove a pin. Returns the pin when set. Nothing else of the plan is touched.
function PP.Pin(p, kind, map, on)
  if not (p and PINTEXT[kind] and map) then return nil end
  local keep = {}
  for _, w in ipairs(PP.Pins(p)) do
    local same = w.map == map and (w.kind == kind or w.kind == CLASH[kind])
    -- "this zone next" is one zone: a new one replaces the old
    if not same and not (on and kind == "next" and w.kind == "next") then keep[#keep + 1] = w end
  end
  local pin
  if on then
    pin = { kind = kind, map = map, zone = zone(map), t = time and time() or 0, cost = PP.PinCost(p, map, kind) }
    keep[#keep + 1] = pin
  end
  p.pins = keep
  if type(DingRushLog) == "table" then DingRushLog.planPins = keep end
  if PP.Dirty then PP.Dirty() end -- new #116: the page's next check redraws (a pin from chat too)
  local RP = DR.Replan -- #795: the next re-plan's Plan.Ladder applies it, no rebuild needed
  if RP and RP.LiveWant then RP:LiveWant(on and "your wish" or "a wish removed") end
  return pin
end

function PP.PinText(w)
  local c = minutes(w.cost)
  return format("%s: %s (%s)%s", PINTEXT[w.kind] or tostring(w.kind), w.zone or zone(w.map), c or PP.NOCOST,
    w.applied and ", applied" or (w.note and (", " .. w.note) or ""))
end
-- new #87: what a pin of `kind` does on this plan (a route's plan has no numbers for smaller and larger)
function PP.PinNote(p, kind)
  if (kind == "smaller" or kind == "larger") and not (type(p.atlas) == "table" and p.atlas.arith) then
    return PINNOTE .. "; a route's plan has no numbers to resize a stay with (an Atlas plan has)"
  end
  return PINNOTE
end

-- /dr pin [next | never | smaller | larger | clear] [zone | n]: with no word, the stored wishes. The zone is a name or a
-- stay number; none means the current stay's.
function PP.PinCommand(rest)
  local p = PP.Active()
  if not p then none() return end
  local kind, more = tostring(rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
  kind = kind:lower()
  local list = PP.Pins(p)
  if kind == "" then
    if #list == 0 then say("pin: no wishes yet. /dr pin next | never | smaller | larger [zone]: " .. PINNOTE) return end
    say(format("pin: %d wish%s, %s", #list, #list == 1 and "" or "es", PINNOTE))
    for _, w in ipairs(list) do say("  " .. PP.PinText(w)) end
    return
  end
  if kind ~= "clear" and not PINTEXT[kind] then
    say("pin: next | never | smaller | larger [zone | stay number], or clear [zone]")
    return
  end
  local map
  if more == "" then
    local s = p.stays[PP.Cur(p)]
    map = type(s) == "table" and s.map
  else
    local picked = PP.Pick(p, more)
    if #picked == 0 then say(format("pin: no stay matches \"%s\" (a zone name or a stay number 1 to %d)", more, #p.stays)) return end
    for _, i in ipairs(picked) do if not p.stays[i].done then map = p.stays[i].map break end end
    map = map or p.stays[picked[1]].map
  end
  if kind == "clear" then
    local n = 0
    for _, k in ipairs(PINS) do if PP.PinOn(p, k, map) then PP.Pin(p, k, map, false); n = n + 1 end end
    say(format("pin: %d wish%s for %s cleared", n, n == 1 and "" or "es", zone(map)))
    return
  end
  local cost = minutes(PP.PinCost(p, map, kind))
  PP.Pin(p, kind, map, true)
  say(format("pin: %s: %s%s; %s", PINTEXT[kind], zone(map), cost and (", costs " .. cost) or (", " .. PP.NOCOST),
    PP.PinNote(p, kind)))
end

-- /dr plan: the header and the stays; /dr plan <n>: one stay's quests, grinds and hand-ins; /dr plan tail [n]: the
-- tail table of the next n stays (new #83); /dr plan tools: the tools on the plan and their payback (new #88);
-- /dr plan options: each option on and its cost in hours to 60 (#260).
function PP.Command(rest)
  local w, more = tostring(rest or ""):match("^%s*(%S*)%s*(.-)%s*$")
  if tostring(rest or ""):find(",", 1, true) and DR.Only then DR.Only.Command(rest) return end -- #839: /dr plan <ids>
  if DR.PlanCode and DR.PlanCode.Command(rest) then return end -- #857: paste, run, saved, export... or a code
  if w:lower() == "log" then PP.LogCommand(more) return end -- #794: the words come before the numbers
  if DR.Plan and DR.Plan.Sub and DR.Plan.Sub(rest) then return end
  local p = PP.Active()
  if not p then none() return end
  if w:lower() == "tools" then
    local lines = PP.ToolLines(p)
    if not lines then say("plan tools: none priced yet (an Atlas plan prices them once a level)") return end
    for _, l in ipairs(lines) do say(l.text) end
    return
  end
  if w:lower() == "options" then -- #260: each option on, its cost in hours to 60
    local lines = DR.Plan.OptionLines and DR.Plan.OptionLines(p)
    if not lines then say("plan options: none on; the plan is the fastest the search finds") return end
    for _, l in ipairs(lines) do say(l.text) end
    return
  end
  if w:lower() == "tail" then
    local lines = PP.TailLines(p, tonumber(more))
    if not lines then say("plan tail: no tail table in this plan (an Atlas plan has one)") return end
    for _, l in ipairs(lines) do say(l) end
    return
  end
  local n = tonumber((tostring(rest or ""):match("^%s*(%d+)")))
  if n then
    local d = PP.Detail(p, floor(n))
    if not d then say(format("plan: no stay %d (there are %d)", floor(n), #p.stays)) return end
    for _, l in ipairs(d) do say(l) end
    return
  end
  for _, l in ipairs(PP.Header(p)) do say(l) end
  for i = 1, #p.stays do
    local r = PP.Stay(p, i)
    if r then say(stayText(r)) end
  end
  say("/dr plan <n> opens one stay; /dr plan log shows the decisions")
end

-- new #182: your wish for a stay (its key): zone in mode "insert" or "replace"; nil drops it. The live router plans
-- again (the audit's why), and Plan.Ladder applies it once it is priced, out of a fight. O(1). -> the wish
function PP.Swap(p, key, zone, mode)
  local Pl = DR.Plan
  if not (p and key and Pl and Pl.SwapWish) then return nil end
  local w = Pl.SwapWish(p, key, zone, mode)
  local RP = DR.Replan
  if w and RP and RP.LiveWant then RP:LiveWant("your zone swap") end
  if w then Pl.SwapWant() end
  if PP.Dirty then PP.Dirty() end
  return w
end

-- new #182: /dr swap <n | zone> <zone> [insert | replace]: the stay by its number or zone, the zone offered for it ->
-- the stay's index, the zone, the mode, or nil, why
local function swapArgs(Pl, p, rest)
  local zn = Pl.ZoneName
  local words = {}
  for w in tostring(rest):lower():gmatch("%S+") do words[#words + 1] = w end
  local mode = "insert"
  if words[#words] == "insert" or words[#words] == "replace" then mode = table.remove(words) end
  local text = table.concat(words, " ")
  local i
  local n, after = text:match("^(%d+)%s+(.+)$")
  if n then i, text = tonumber(n), after
  else
    for _, k in ipairs(Pl.SwapStays(p)) do
      local name = zn(p.stays[k].map):lower()
      if text:sub(1, #name + 1) == name .. " " then i, text = k, text:sub(#name + 2) break end
    end
  end
  if not i then return nil, "say the stay: its number or its zone" end
  local W = Pl.SwapCosts(p)
  if not W then
    Pl.SwapWant()
    return nil, "pricing\226\128\166 (/dr swap again shows the zones offered)"
  end
  local zones = Pl.SwapZones(p, i, W) or {}
  for _, z in ipairs(zones) do if zn(z.zone):lower() == text then return i, z.zone, mode end end
  for _, z in ipairs(zones) do if zn(z.zone):lower():sub(1, #text) == text then return i, z.zone, mode end end
  return nil, "no zone \"" .. text .. "\" offered for stay " .. i
end

-- Favourite and banned zones for the swap (#183). A favourite is the Settings' preferred zone, a ban the "never this zone" pin; a zone is in one list at most.
local function favOn(map) local t = DR.Pref and DR.Pref("preferZones"); return type(t) == "table" and t[map] ~= nil end
-- Favourite (on) or not: the preferred zone set or cleared through the Settings; a favourite clears the ban.
function PP.SwapFav(p, map, on)
  local S = DR.Settings
  map = tonumber(map)
  if not (map and S and S.SetZone) then return false end
  if on and p and PP.PinOn(p, "never", map) then PP.Pin(p, "never", map, false) end
  if on or favOn(map) then S.SetZone("preferZones", map, zone(map), on and true or false) end
  if PP.Dirty then PP.Dirty() end
  return true
end
-- Ban (on) or not: the never pin; a ban clears the favourite and lapses your pending wishes for the zone.
function PP.SwapBan(p, map, on)
  map = tonumber(map)
  if not (p and map) then return false end
  if on then
    if favOn(map) and DR.Settings then DR.Settings.SetZone("preferZones", map, nil, false) end
    PP.Pin(p, "never", map, true)
    if DR.Plan.SwapBanned then DR.Plan.SwapBanned(p, map) end
  elseif PP.PinOn(p, "never", map) then
    PP.Pin(p, "never", map, false)
  end
  return true
end
-- The zone's lists in words ("favourite", "banned", "avoided") or nil.
function PP.SwapListOf(p, map)
  if p and PP.PinOn(p, "never", map) then return "banned" end
  local v = DR.ZonePref and DR.ZonePref(map) or 0
  return v > 0 and "favourite" or (v < 0 and "avoided" or nil)
end
-- The right-click menu's entries on a zone line: {{label, fn}...}
function PP.SwapMenuEntries(p, map)
  local function act(fn) return function() fn(); if PP.Refresh then PP.Refresh() end end end
  return {
    { "Favourite", act(function() PP.SwapFav(p, map, true) end) },
    { "Ban", act(function() PP.SwapBan(p, map, true) end) },
    { "Clear", act(function() PP.SwapBan(p, map, false); PP.SwapFav(p, map, false) end) },
  }
end
-- The menu (MenuUtil, never a dropdown template: taint, #138); without it the commands in chat. -> true when shown
function PP.SwapMenu(owner, map)
  local p = PP.Record()
  local MU = _G.MenuUtil
  local name = zone(map)
  local l = p and PP.SwapListOf(p, map)
  if p and MU and MU.CreateContextMenu then
    local ok = pcall(MU.CreateContextMenu, owner, function(_, root)
      root:CreateTitle(name .. (l and (" (" .. l .. ")") or ""))
      for _, e in ipairs(PP.SwapMenuEntries(p, map)) do root:CreateButton(e[1], e[2]) end
    end)
    if ok then return true end
  end
  say(format("swap: /dr swap fav | ban | unfav | unban %s", name))
  return false
end
-- Your favourites and bans in one line for the Plan page, or nil when there are none.
function PP.SwapMarks(p)
  local fav, ban = {}, {}
  for _, v in pairs(DR.Pref and DR.Pref("preferZones") or {}) do fav[#fav + 1] = tostring(v) end
  for _, w in ipairs(PP.Pins(p)) do if w.kind == "never" then ban[#ban + 1] = w.zone or zone(w.map) end end
  if #fav == 0 and #ban == 0 then return nil end
  table.sort(fav)
  table.sort(ban)
  return format("Your zones: favourite %s; banned %s (right-click a zone line, or /dr swap fav | ban | unfav | unban "
    .. "<zone>)", #fav > 0 and table.concat(fav, ", ") or "none", #ban > 0 and table.concat(ban, ", ") or "none")
end
-- The zone a command names: your lists' zones, the plan's, the zones offered, then any zone by its name -> map or nil
local function swapZone(Pl, p, text)
  text = text:lower()
  local maps, seen = {}, {}
  local function add(m) m = tonumber(m); if m and not seen[m] then seen[m] = true; maps[#maps + 1] = m end end
  for m in pairs(DR.Pref and DR.Pref("preferZones") or {}) do add(m) end
  for m in pairs(DR.Pref and DR.Pref("avoidZones") or {}) do add(m) end
  for _, w in ipairs(PP.Pins(p)) do add(w.map) end
  for _, s in ipairs(p.stays) do if type(s) == "table" then add(s.map) end end
  local W = Pl.SwapCosts and Pl.SwapCosts(p)
  for _, z in ipairs(W and W.idx and W.idx.zones or {}) do add(z) end
  for _, m in ipairs(maps) do if zone(m):lower() == text then return m end end
  for _, m in ipairs(maps) do if zone(m):lower():sub(1, #text) == text then return m end end
  local S = DR.Settings
  return S and S.FindZone and S.FindZone(text) or nil
end
local LISTCMD = { fav = { PP.SwapFav, true, "a favourite" }, unfav = { PP.SwapFav, false, "no longer a favourite" },
  ban = { PP.SwapBan, true, "banned" }, unban = { PP.SwapBan, false, "no longer banned" } }
local function listCommand(Pl, p, verb, text)
  if text == "" then say("swap: " .. (PP.SwapMarks(p) or "no favourite or banned zones")) return end
  local map = swapZone(Pl, p, text)
  if not map then say("swap: no zone called \"" .. text .. "\"") return end
  local c = LISTCMD[verb]
  c[1](p, map, c[2])
  say(format("swap: %s is %s%s", zone(map), c[3], verb == "ban" and (" (" .. PP.PINNOTE .. ")") or ""))
end

-- /dr swap (#121): the other zones of the next stays with their costs, as the Plan page shows them; asks the job for
-- the prices it lacks ("pricing..." until then). new #182: /dr swap <n | zone> <zone> [insert | replace] wishes a
-- swap (K.swapApply on), /dr swap clear drops your wishes. new #183: /dr swap fav | ban | unfav | unban <zone>.
function PP.SwapCommand(rest)
  local Pl = DR.Plan
  local p = PP.Active()
  if not p then none() return end
  if not Pl.K.swap then say("swap: zone swaps are off (/dr plan set swap true turns them on)") return end
  local arg = tostring(rest or ""):match("^%s*(.-)%s*$")
  local verb, text = arg:match("^(%a+)%s*(.-)$")
  if verb and LISTCMD[verb:lower()] then listCommand(Pl, p, verb:lower(), text) return end
  local ok, why = Pl.SwapAble(p)
  if not ok then say("swap: " .. why) return end
  local clr = arg:lower():match("^clear%s*(.-)$")
  if clr and clr ~= "" then
    -- (new #182: a map your replace left out, let back into the re-flows)
    local back
    for map in pairs(Pl.SwapExcl(p) or {}) do if zone(map):lower() == clr then back = map end end
    if back and Pl.SwapAllow(back) then
      say(format("swap: %s is no longer left out", zone(back)))
      if PP.Dirty then PP.Dirty() end
    else say("swap: no zone \"" .. clr .. "\" is left out by a replace") end
    return
  elseif clr then
    local sw = Pl.SwapBook(p)
    for k in pairs(sw.wish) do sw.wish[k] = nil end
    say("swap: your wishes dropped")
    return
  end
  if arg ~= "" then
    if not Pl.K.swapApply then say("swap: applying a swap is off (/dr plan set swapApply true turns it on)") return end
    local i, z, mode = swapArgs(Pl, p, arg)
    if not i then say("swap: " .. tostring(z)) return end
    PP.Swap(p, Pl.StayKey(p.stays[i]), z, mode)
    say(format("swap: %s for stay %d (%s), %s: applied at the plan's next build once priced", zone(z), i,
      zone(p.stays[i].map), mode))
    return
  end
  local queued = Pl.SwapWant()
  local stays = Pl.SwapStays(p)
  say(format("swap: other zones for the next %d stays, each priced like for like to 60 (the Route · My plan page shows them under "
    .. "each stay you open)", #stays))
  for _, i in ipairs(stays) do
    local SL = Pl.SwapLines(p, i)
    say(format("%d. %s: %s", i, zone(p.stays[i].map), SL.head))
    for _, r in ipairs(SL.rows) do say("    " .. r.text) end
  end
  if queued then say("swap: pricing\226\128\166 (/dr swap again shows the figures as they come)") end
end

-- /dr splits [levels | stays]: the splits view in chat.
function PP.SplitsCommand(rest)
  local p = PP.Active()
  if not p then none() return end
  local w = tostring(rest or ""):match("^%s*(%S*)"):lower()
  for _, l in ipairs(PP.SplitLines(p, (w == "levels" or w == "stays") and w or nil)) do say(l.text) end
end

-- /dr audit [stays]: Recorder.lua's hourly audit (prev) and then, with a plan, the per-stay table; "stays" is the
-- table alone. "last" stays the hourly summaries.
function PP.AuditCommand(rest, prev)
  local w = tostring(rest or ""):match("^%s*(%S*)"):lower()
  if w ~= "stays" and prev then prev(rest) end
  if w == "last" then return end
  local p = PP.Active()
  if not p then
    if w == "stays" then none() end
    return
  end
  for _, l in ipairs(PP.AuditLines(p)) do say(l) end
end

-- /dr advice [reset]: what the player blocked with the X (not offered again), or forget it (and the skips).
function PP.AdviceCommand(rest)
  local w = tostring(rest or ""):match("^%s*(%S*)"):lower()
  if w == "reset" then
    local n = DR.AdviceReset and DR:AdviceReset() or 0
    say(format("advice: forgot %d refused offer%s; they can be offered again", n, n == 1 and "" or "s"))
    return
  end
  local r = type(DingRushLog) == "table" and type(DingRushLog.refused) == "table" and DingRushLog.refused or {}
  local keys = {}
  for k in pairs(r) do if DR.AdviceBlocked and DR.AdviceBlocked(k) then keys[#keys + 1] = k end end
  table.sort(keys)
  local off = 0
  for k in pairs(DR.adviceSkip or {}) do if DR.AdviceSkipped and DR.AdviceSkipped(k) then off = off + 1 end end
  local tail = off > 0 and format("; %d put off for now with next", off) or ""
  if #keys == 0 then say("advice: nothing is blocked (the x on an offer blocks it)" .. tail) return end
  say(format("advice: %d offer%s blocked with the x, not offered again (/dr advice reset forgets them)%s", #keys, #keys == 1 and "" or "s", tail))
  for _, k in ipairs(keys) do say("  " .. k) end
end

-- /dr plan log [n]: the last decisions (time, kind, text).
function PP.LogCommand(more)
  local p = PP.Active()
  if not p then none() return end
  local lines = PP.LogLines(p, tonumber(more))
  if #lines == 0 then say("plan log: no decisions yet") return end
  say("plan log: the last " .. #lines .. " decisions (time, kind, text)")
  for _, l in ipairs(lines) do say("  " .. l) end
end

-- Install the commands over whatever is registered: ours
-- handle their words and hand the rest on. Again at PLAYER_LOGIN, when every file has loaded.
local function wrap(name, handler)
  local cur = DR.commands[name]
  if cur and PP.mine and PP.mine[name] == cur then return end
  local mine = function(rest) handler(rest, cur) end
  PP.mine = PP.mine or {}
  PP.mine[name] = mine
  DR.commands[name] = mine
end
function PP.Install()
  if not DR.commands then return end
  DR.commands.plan = PP.Command
  DR.commands.splits = PP.SplitsCommand
  DR.commands.advice = PP.AdviceCommand
  DR.commands.ledger = PP.LedgerCommand
  DR.commands.pin = PP.PinCommand
  DR.commands.swap = PP.SwapCommand
  wrap("audit", PP.AuditCommand)
end
PP.Install()
local ev = CreateFrame("Frame") -- again at login, over the commands other files set since (the page is DingRush_Options's)
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", DR.Safe("plan commands login", function() PP.Install() end))

