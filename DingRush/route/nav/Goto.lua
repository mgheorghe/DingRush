-- /dr goto (#216): a place, or a quest's giver, objectives or hand-in (with the quests that lead to it), put in front
-- of the route as steps of its own; the first is NOW and the route carries on after them. A new plan gets them in
-- front again until they are done. DR.Goto.Quest is the call for other parts (the dungeon panel, #217).
local _, DR = ...
local Nav = DR.Nav
local Goto = {}
DR.Goto = Goto

local floor, min, max = math.floor, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local concat = table.concat
local say, state, hasPos = Nav._.say, Nav._.state, Nav._.hasPos
local inLog, objectivesDone, turnedIn = Nav._.inLog, Nav._.objectivesDone, Nav._.turnedIn
local indexRoute, addHistory = Nav._.indexRoute, Nav._.addHistory

local K = {
  TTL = 3 * 3600,  -- a goto older than this is not put in front of a new plan any more
  MAX_CHAIN = 8,  -- prerequisites walked back from the quest asked for
  MAX_LIST = 8,  -- candidates named when a name is ambiguous
}
Goto.K = K
local ZONE_YD, TOWN_YD, SPOT_YD, HUNT_YD = 150, 40, 20, 60 -- arrival radii
local KIND_RANK = { town = 3, dungeon = 2, zone = 1 }
local VERB = { ACCEPT = "accept", COMPLETE = "do", TURNIN = "turn in", RUN = "go to" }

local function plain(v) return DR.Plain and DR.Plain(v) or v end
local function qdb(q, field)
  local D = DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end
local function questName(q) return Nav.QuestieName(q) or Nav.QuestName(q) end
local function herePt()
  local m, x, y = DR.Pos()
  if m and x and y then return { map = m, x = x, y = y } end
  return nil
end
local function record()
  local R = type(DingRushLog) == "table" and DingRushLog.lpGoto or nil
  return type(R) == "table" and type(R.defs) == "table" and R or nil
end
local function tagOf(s)
  local t = type(s) == "table" and s.lpGoto
  if type(t) ~= "string" then return nil end
  local id, k = t:match("^(%d+):(%d+)$")
  return tonumber(id), tonumber(k)
end

-- Names: one rule for places and quests
-- "The Farsen's Watch!" -> "farsens watch"
local function norm(s)
  return (tostring(s or ""):lower():gsub("'", ""):gsub("^the ", ""):gsub("[%p%s]+", " "):gsub("^ ", ""):gsub(" $", ""))
end
Goto.Norm = norm

-- 3: the same name, 2: the name starts with the text, 1: every word of the text is in it, 0: no match
local function score(name, t)
  local n = norm(name)
  if n == "" or t == "" then return 0 end
  if n == t then return 3 end
  if n:sub(1, #t) == t then return 2 end
  for w in t:gmatch("%S+") do if not n:find(w, 1, true) then return 0 end end
  return 1
end
Goto.Score = score

-- The best tier of cands ({score, rank, ...}): the one candidate, or nil and the tier (several, best rank first).
local function pick(cands)
  local top = 0
  for _, c in ipairs(cands) do if c.score > top then top = c.score end end
  local tier = {}
  for _, c in ipairs(cands) do if c.score == top then tier[#tier + 1] = c end end
  table.sort(tier, function(a, b)
    if a.rank ~= b.rank then return a.rank > b.rank end
    return tostring(a.name) < tostring(b.name)
  end)
  if #tier == 1 then return tier[1], tier end
  -- the same name several times (a town and its zone, a quest per faction or chain part): the best rank wins
  local same = top == 3
  for k = 2, #tier do if norm(tier[k].name) ~= norm(tier[1].name) then same = false break end end
  if same and tier[1].rank > tier[2].rank then return tier[1], tier end
  return nil, tier
end

---------------------------------------------------------------------------
-- Places: towns (flight masters), dungeon entrances, zones, coordinates
---------------------------------------------------------------------------
local function mySide()
  local f = UnitFactionGroup and plain(UnitFactionGroup("player"))
  return f == "Horde" and "H" or "A"
end

-- the zones the data knows: their flight masters', borders' and docks' maps, the areas' maps and yours
local function zoneMaps()
  local maps, TD = {}, DR.TRAVEL_DATA
  if type(TD) == "table" then
    for _, f in ipairs(TD.fms or {}) do if tonumber(f[2]) then maps[f[2]] = true end end
    for _, b in ipairs(TD.borders or {}) do
      if tonumber(b[1]) then maps[b[1]] = true end
      if tonumber(b[4]) then maps[b[4]] = true end
    end
    for _, d in ipairs(TD.docks or {}) do if tonumber(d[3]) then maps[d[3]] = true end end
  end
  local z = DR.Data and DR.Data.zones
  if type(z) == "table" then for _, ui in pairs(z) do if tonumber(ui) then maps[ui] = true end end end
  local m = DR.Pos()
  if m then maps[m] = true end
  return maps
end

-- every place that matches t: {name, kind, map, x, y, radius, score, rank}
function Goto.Places(text)
  local t, out, byKey = norm(text), {}, {}
  if t == "" then return out end
  local function add(name, kind, map, x, y, radius, sc, extra)
    if sc <= 0 or not (tonumber(map) and tonumber(x) and tonumber(y)) then return end
    local key = kind .. ":" .. norm(name) .. ":" .. tostring(map)
    local c = byKey[key]
    if c then c.score = max(c.score, sc) return end
    c = { name = name, kind = kind, map = map, x = x, y = y, radius = radius, score = sc, rank = KIND_RANK[kind] or 0 }
    if extra then for k, v in pairs(extra) do c[k] = v end end
    byKey[key] = c
    out[#out + 1] = c
  end
  local side, TD = mySide(), DR.TRAVEL_DATA
  local fmOf = {} -- map -> your side's flight master there (a zone's point)
  for _, f in ipairs(type(TD) == "table" and TD.fms or {}) do
    if type(f[6]) == "string" and (type(f[5]) ~= "string" or f[5]:find(side, 1, true)) then
      local town = f[6]:match("^([^,(]+)") or f[6]
      town = town:gsub("%s+$", "")
      add(town, "town", f[2], f[3], f[4], TOWN_YD, max(score(town, t), score(f[6], t)), { npc = f[1], full = f[6] })
      fmOf[f[2]] = fmOf[f[2]] or f
    end
  end
  local D = DR.Dungeon
  local dd = D and D.Data and D.Data()
  local found = D and D.Find and D.Find(text) -- its aliases ("sfk", "gnomer")
  for _, e in ipairs(dd and dd.list or {}) do
    if type(e) == "table" and e.name then
      add(e.name, "dungeon", tonumber(e.map), tonumber(e.x), tonumber(e.y), SPOT_YD, e == found and 3 or score(e.name, t),
        { key = e.key })
    end
  end
  for map in pairs(zoneMaps()) do
    local nm = DR.ZoneName(map)
    if nm ~= "an unnamed zone" then
      local f = fmOf[map]
      add(nm, "zone", map, f and f[3] or 50, f and f[4] or 50, ZONE_YD, score(nm, t))
    end
  end
  if Goto.MorePlaces then Goto.MorePlaces(t, out, add) end -- #218: NPCs and hub blocks (GotoMore.lua)
  return out
end

-- "Dun Morogh 53 47" / "53.2, 47.8" -> "Dun Morogh", 53, 47 (the name may be empty); else the text
local function splitCoords(text)
  local name, x, y = tostring(text):match("^(.-)%s*(%d+%.?%d*)%s*[,%s]%s*(%d+%.?%d*)$")
  x, y = tonumber(x), tonumber(y)
  if x and y and x >= 0 and x <= 100 and y >= 0 and y <= 100 then return name, x, y end
  return text, nil, nil
end

-- The RUN step def of a place text, or nil, why (with the candidates when ambiguous).
function Goto.PlaceDef(text)
  if Goto.PinDef and Goto.PINS[norm(text)] then return Goto.PinDef(text) end -- #218: the map's cursor or pin
  local name, x, y = splitCoords(text)
  local c, tier
  if x and name == "" then
    local m = DR.Pos()
    if not m then return nil, "where you are is not known" end
    c = { name = DR.ZoneName(m), kind = "zone", map = m }
  else
    local cands = Goto.Places(name)
    if x then -- coordinates: a place's map
      local zs = {}
      for _, p in ipairs(cands) do if p.kind ~= "dungeon" then zs[#zs + 1] = p end end
      cands = zs
    end
    if #cands == 0 then return nil, "no place named '" .. tostring(name) .. "'" end
    c, tier = pick(cands)
    if not c then return nil, "ambiguous", tier end
  end
  local def = { type = "RUN", map = c.map, x = c.x, y = c.y, radius = c.radius, kind = c.kind }
  if x then
    def.x, def.y, def.radius = x, y, SPOT_YD
    def.name = format("%s %.1f, %.1f", DR.ZoneName(c.map), x, y)
  elseif c.kind == "dungeon" then
    def.name = c.name .. " (entrance)"
  else
    def.name = c.name
  end
  return def
end

-- Quests: names, the chain before one, its steps
-- Your race may take q (QuestieDB's requiredRaces bit mask; an unknown race takes all)
local function raceOk(q)
  local RO = DR.Data and DR.Data.World and DR.Data.World("races") -- #788: overrides.json "races" win
  local m = tonumber(RO and RO[q] or qdb(q, "requiredRaces")) or 0
  if m <= 0 then return true end
  local id = UnitRace and tonumber(plain(select(3, UnitRace("player"))))
  local b = id and DR.RaceMask(id) or 0
  return b <= 0 or DR.MaskOverlaps(m, b)
end

Goto.RaceOk = raceOk -- #841: /dr rep

local function questRank(q)
  if inLog(q) then return 3 end
  if turnedIn(q) then return 0 end
  return 1
end

-- every quest whose name matches t: {q, name, score, rank}: the log, the route, the dungeon guides, QuestieDB
function Goto.Quests(text)
  local t, out, seen = norm(text), {}, {}
  if t == "" then return out end
  local function add(q, name, check)
    q = tonumber(q)
    if not q or seen[q] or type(name) ~= "string" or name:find("^[<%[]") then return end
    local sc = score(name, t)
    if sc > 0 and (not check or raceOk(q)) then
      seen[q] = true
      out[#out + 1] = { q = q, name = name, score = sc, rank = questRank(q) }
    end
  end
  for _, q in ipairs(DR.LogQuestIds and DR.LogQuestIds() or {}) do add(q, questName(q)) end
  for q, name in pairs(Nav.names) do add(q, name) end
  local D = DR.Dungeon
  local c = D and D.Char and D.Char()
  for _, g in pairs(c and type(c.guides) == "table" and c.guides or {}) do
    for _, s in ipairs(type(g) == "table" and type(g.steps) == "table" and g.steps or {}) do
      if type(s) == "table" and s.q then add(s.q, s.name or Nav.QuestieName(s.q)) end
    end
  end
  local DB = DR.Data.Quests()
  if type(DB) == "table" and DB.GetAllIds then
    local ok, ids = pcall(DB.GetAllIds)
    for _, q in ipairs(ok and type(ids) == "table" and ids or {}) do
      if not seen[q] then add(q, qdb(q, "name"), true) end
    end
  end
  return out
end

-- q (an id) or a name -> q, or nil, why, the candidates when ambiguous
function Goto.FindQuest(text)
  local q = tonumber(text)
  if q then return floor(q) end
  local cands = Goto.Quests(text)
  if #cands == 0 then return nil, "no quest named '" .. tostring(text) .. "'" end
  local c, tier = pick(cands)
  if c then return c.q end
  return nil, "ambiguous", tier
end

-- The quests to turn in before q can be taken, the first first (Nav.Prereqs: the route, QuestieDB, the chain); own: the
-- quests a plan does itself, taken first where one of several is enough (#1236).
function Goto.Chain(q, own)
  local out, seen = {}, { [q] = true }
  local function visit(x, depth)
    if depth > K.MAX_CHAIN then return end
    local pr = Nav.Prereqs and Nav.Prereqs(x)
    if not pr then return end
    local need = {}
    for _, p in ipairs(pr.all or {}) do if not turnedIn(p) then need[#need + 1] = p end end
    if #(pr.any or {}) > 0 then
      local met, take, mine = false, nil, nil
      for _, p in ipairs(pr.any) do
        if turnedIn(p) then met = true break end
        if inLog(p) and not take then take = p end
        if own and own[p] and not mine then mine = p end
      end
      if not met then need[#need + 1] = take or mine or pr.any[1] end
    end
    for _, p in ipairs(need) do
      if not seen[p] then
        seen[p] = true
        if not inLog(p) then visit(p, depth + 1) end
        out[#out + 1] = p
      end
    end
  end
  visit(q, 1)
  return out
end

-- where q's objectives are (the live router's spot, nearest ref): {map, x, y} or nil
local function objectiveSpot(q, ref)
  local RP = DR.Replan
  local H = RP and RP.LiveHelp
  if not (H and H.spot and H.facts) then return nil end
  local okF, f = pcall(H.facts, q)
  if not (okF and f) then return nil end
  local ok, p = pcall(H.spot, q, f, ref or herePt(), Nav.MyLevel())
  if ok and type(p) == "table" and hasPos(p) then return p end
  return nil
end

local function questDef(kind, q, why, ref)
  local a = { type = kind, q = q, name = questName(q), note = why }
  if kind == "ACCEPT" then
    local g = DR.PlanPool and DR.PlanPool.Givers.Kept(q) or Nav.QuestieStart(q) -- #1416
    if g then
      a.npc, a.object, a.map, a.x, a.y = g.npc, g.object, g.map, g.x, g.y
      if g.inside then a.note = format("%s; inside %s", tostring(why), g.inside) end -- #899
    end
  elseif kind == "COMPLETE" then
    local t = Goto.Talk and Goto.Talk(q, ref) -- #839: kill credit on a friendly NPC is a talk at its spawn
    local p = not t and objectiveSpot(q, ref)
    if t then
      a.npc, a.talk, a.map, a.x, a.y, a.radius = t.npc, t.name, t.map, t.x, t.y, SPOT_YD
      a.note = format("Talk to %s; %s", tostring(t.name or "the NPC"), tostring(why))
    elseif p then a.map, a.x, a.y, a.radius = p.map, p.x, p.y, HUNT_YD end
  elseif kind == "TURNIN" then -- #839: the finisher's nearest spawn (NPC or object)
    local t = Nav.QuestieTurnin and Nav.QuestieTurnin(q)
    if t then
      a.npc, a.object, a.map, a.x, a.y = t.npc, t.object, t.map, t.x, t.y
      if t.inside then a.note = format("%s; inside %s", tostring(why), t.inside) end -- #899
    end
  end
  if not hasPos(a) and Goto.NoPos then Goto.NoPos(a) end -- #218: an item's giver, no spawn data (GotoMore.lua)
  return a
end

-- #1418: is all that quest q asks for (its objectives o) the one item that starts it or that its giver hands you: in
-- your bags as you take it
local function inHand(q, o)
  local by, from, any = {}, qdb(q, "startedBy"), false
  by[tonumber(qdb(q, "sourceItemId")) or 0] = true
  for _, id in pairs(type(from) == "table" and type(from[3]) == "table" and from[3] or {}) do by[tonumber(id) or 0] = true end
  by[0] = nil
  for kind, v in pairs(o) do
    if type(v) ~= "table" or kind ~= 3 and next(v) then return false end
    for _, it in pairs(kind == 3 and v or {}) do
      if not by[tonumber(type(it) == "table" and it[1] or it) or -1] then return false end
      any = true
    end
  end
  local n = any and qdb(q, "objCounts")
  for _, c in pairs(type(n) == "table" and type(n[3]) == "table" and n[3] or {}) do if (tonumber(c) or 1) > 1 then return false end end
  return any
end

-- #1291: the data knows quest q, lists nothing to do for it and its hand-in is outside: taking it is all its work (so too
-- when it asks only for an item you get with it, #1418). A quest in the log goes by the log (objectivesDone); one handed
-- in inside a dungeon keeps the step its run does.
local function noWork(q)
  if inLog(q) or not qdb(q, "name") or qdb(q, "triggerEnd") then return false end
  local o = qdb(q, "objectives")
  o = type(o) == "table" and o or {}
  local bare = true
  for _, v in pairs(o) do bare = bare and type(v) == "table" and not next(v) end
  if not (bare or inHand(q, o)) then return false end
  return not DR.PlanPool.Runs.Inside(q, true)
end
Goto.NoWork = noWork

-- The step defs for quest q: mode nil ("quest": what is next for it), "start", "objective" or "turnin". work: the caller
-- has work for q whatever the data lists (a plan's objective line). -> defs, or nil and why
function Goto.QuestDefs(q, mode, own, work)
  q = tonumber(q)
  if not q then return nil, "no quest" end
  if turnedIn(q) then return nil, Nav.ChatName(q, questName(q)) .. " is turned in already" end
  local defs = {}
  local function add(kind, x, why)
    local last = defs[#defs]
    defs[#defs + 1] = questDef(kind, x, why, last and hasPos(last) and last or nil)
  end
  local target = questName(q)
  local need = mode ~= "start" and Goto.Need and Goto.Need(q) -- #747: a summon item and the steps that make it
  local function addNeed()
    for _, a in ipairs(need and need.steps or {}) do
      a.note = format("before %s: it needs the %s", tostring(target), need.name)
      defs[#defs + 1] = a
    end
  end
  local function objective()
    add("COMPLETE", q, "you asked: its objectives")
    if need then defs[#defs].note = defs[#defs].note .. "; " .. tostring(need.use) end
  end
  if inLog(q) then
    if mode == "turnin" or objectivesDone(q) then
      add("TURNIN", q, "you asked: its hand-in")
    else
      addNeed()
      objective()
      add("TURNIN", q, "you asked: its hand-in")
    end
    return defs
  end
  for _, p in ipairs(Goto.Chain(q, own)) do
    local why = "before " .. target
    if not inLog(p) then add("ACCEPT", p, why) end
    if not (objectivesDone(p) or noWork(p)) then add("COMPLETE", p, why) end
    add("TURNIN", p, why)
  end
  addNeed()
  add("ACCEPT", q, "you asked: its giver")
  if mode == "objective" or mode == "turnin" then
    if work or need or not noWork(q) then objective() end
    add("TURNIN", q, "you asked: its hand-in")
  end
  return defs
end

---------------------------------------------------------------------------
-- The steps: in front of the pointer, held, kept over new plans
---------------------------------------------------------------------------
local function copy(t)
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  return c
end

-- defs in front of view index i (each through Nav.AppendAdhoc, kept in nav.adhoc); the steps put in
local function put(defs, i)
  local n, r = state(), Nav.route
  n.adhoc = n.adhoc or {}
  local steps = {} -- a copy: without a saved order the view is route.steps itself, which AppendAdhoc grows
  for j, s in ipairs(Nav.steps) do steps[j] = s end
  local view, added = {}, {}
  for j = 1, i - 1 do view[#view + 1] = steps[j] end
  for _, a in ipairs(defs) do
    local c = copy(a)
    n.adhoc[#n.adhoc + 1] = c
    local s = Nav.AppendAdhoc(r, c)
    view[#view + 1] = s
    added[#added + 1] = s
  end
  for j = i, #steps do view[#view + 1] = steps[j] end
  local order = {}
  for j, s in ipairs(view) do order[j] = s._idx end
  Nav.steps, n.order = view, order
  indexRoute(view, r)
  return added
end

-- Take record id's steps out of the view (behind the pointer too: the pointer keeps its step). -> how many
local function drop(id)
  local n = state()
  if not (n and Nav.route and id) then return 0 end
  local view, k, before = {}, 0, 0
  for j, s in ipairs(Nav.steps) do
    if tagOf(s) == id then
      k = k + 1
      if j < (n.step or 1) then before = before + 1 end
    else
      view[#view + 1] = s
    end
  end
  if k == 0 then return 0 end
  n.step = max(1, (n.step or 1) - before)
  Nav:ApplyOrder(view, "goto-off", k)
  return k
end

-- Record id's steps passed (behind the pointer) or gone from the view are done; all done ends it.
function Goto.Sweep()
  local R, n = record(), state()
  if not (R and n and Nav.route) or R.made ~= Nav.route.made then return end
  local seen = {}
  for j, s in ipairs(Nav.steps) do
    local id, k = tagOf(s)
    if id == R.id and k then
      seen[k] = true
      if j < (n.step or 1) then R.defs[k].done = true end
    end
  end
  local left = 0
  for k, a in ipairs(R.defs) do
    if not seen[k] then a.done = true end
    if not a.done then left = left + 1 end
  end
  if left == 0 then DingRushLog.lpGoto = nil end
end

local function stepOf(a)
  local s = copy(a)
  s.lpGoto = nil
  return s
end

local function hold(i)
  local n = state()
  n.step = i
  n.hold = i
  n.holdSat = Nav:Satisfied(Nav.steps[i], true, i) and true or false
end

-- A goto is given up after K.TTL; a focus (#1397) lasts until it is done or released.
function Goto.Expired(R) return not R.focus and time() - (tonumber(R.t) or 0) > K.TTL end

-- A new route (a live plan, a new planner route) came without the goto's steps: the ones not done go in front
-- again, the first held. -> the count put in. The same route: Sweep.
function Goto.Ensure()
  local R, n, r = record(), state(), Nav.route
  if not (R and n and r) then return 0 end
  if Goto.Expired(R) then
    DingRushLog.lpGoto = nil
    return 0
  end
  if R.made == r.made then
    Goto.Sweep()
    return 0
  end
  local left = {}
  for k, a in ipairs(R.defs) do
    if a.done or Nav:Satisfied(stepOf(a), false, nil) then
      a.done = true
    else
      local c = copy(a)
      c.lpGoto = R.id .. ":" .. k
      left[#left + 1] = c
    end
  end
  if #left == 0 then
    DingRushLog.lpGoto = nil
    return 0
  end
  R.made = r.made
  local i = max(1, min(tonumber(n.step) or 1, #Nav.steps + 1))
  put(left, i)
  hold(i)
  addHistory(n, i, i, "goto-again")
  return #left
end

local function whereText(s)
  if not hasPos(s) then return nil end
  return format("%s %.1f, %.1f", DR.ZoneName(s.map), s.x, s.y)
end

-- the way there as the NOW card prices it (TravelNet.Way): "~4m, flight to Ironforge"
local function wayText(s)
  local here, T = herePt(), DR.TravelNet
  if not (here and hasPos(s) and T and T.Way) then return nil end
  local ok, w = pcall(T.Way, here, s)
  if not (ok and type(w) == "table" and tonumber(w.sec)) then return nil end
  return "~" .. Nav.FmtTime(w.sec) .. (w.says and (", " .. w.says) or "")
end

-- Put defs in front of NOW (replacing an earlier goto), the first one NOW. focus: the quest you focused (QuestFocus.lua).
-- -> true, the chat line
function Goto.Insert(defs, what, focus)
  local n, r = state(), Nav.route
  if not (n and r) then return false, "no route yet" end
  local open = {}
  for _, a in ipairs(defs or {}) do
    if not Nav:Satisfied(stepOf(a), false, nil) then open[#open + 1] = a end
  end
  if #open == 0 then return false, tostring(what or "that") .. ": done already, nothing to go to" end
  local old = record()
  if old then drop(old.id) end
  DingRushLog.lpGotoN = (tonumber(DingRushLog.lpGotoN) or 0) + 1
  local id = DingRushLog.lpGotoN
  local R = { id = id, t = time(), what = what, made = r.made, defs = {}, focus = focus }
  for k, a in ipairs(open) do
    local c = copy(a)
    c.lpGoto = nil
    R.defs[k] = c
    a.lpGoto = id .. ":" .. k
  end
  DingRushLog.lpGoto = R
  local i = max(1, min(tonumber(n.step) or 1, #Nav.steps + 1))
  local added = put(open, i)
  Nav:Go(i, "goto")
  local s = added[1]
  local t, name = Nav:StepTitle(s)
  if s.q then name = Nav.ChatName(s.q, name) end
  -- #747: an item step's name says it all ("Kill Qiaga the Keeper ... for the Sacred Mallet")
  local head = focus and "Focus: " or "Goto (NOW): "
  local parts = { s.get and (head .. tostring(name)) or format("%s%s %s", head, VERB[t] or t, tostring(name)) }
  local NDB = _G.NpcDB
  local okN, npc = false, nil
  if s.npc and not s.get and type(NDB) == "table" and NDB.Get then okN, npc = pcall(NDB.Get, s.npc, "name") end
  if okN and type(npc) == "string" then parts[#parts + 1] = " at " .. npc end
  local wh = whereText(s)
  if wh and wh ~= s.name then parts[#parts + 1] = " (" .. wh .. ")" end
  local way = wayText(s)
  if way then parts[#parts + 1] = " - " .. way end
  if #added > 1 then
    local names, seen = {}, {}
    for k = 2, #added do
      local q = added[k].q
      if q and not seen[q] then seen[q] = true; names[#names + 1] = Nav.ChatName(q, added[k].name) end
    end
    parts[#parts + 1] = format("; then %d more step%s%s", #added - 1, #added == 2 and "" or "s",
      #names > 0 and (" (" .. concat(names, ", ") .. ")") or "")
  end
  for _, a in ipairs(added) do -- the first quest you can't take yet
    local req = a.type == "ACCEPT" and a.q and tonumber(qdb(a.q, "requiredLevel"))
    if req and req > Nav.MyLevel() then
      parts[#parts + 1] = format(" - %s needs level %d", Nav.ChatName(a.q, a.name), req)
      break
    end
  end
  local text = concat(parts)
  local Rt = DR.Router
  if Rt and Rt.Decide then -- /dr why lists it with the router's decisions
    local ok, err = pcall(Rt.Decide, Rt, "goto", text, s, s.q)
    if not ok then DR:Error("goto why", err) end
  end
  return true, text
end

-- Take the goto's steps out. -> how many
function Goto.Clear()
  local R = record()
  if not R then return 0 end
  local k = drop(R.id)
  DingRushLog.lpGoto = nil
  if k > 0 and Nav.StepChanged then Nav:StepChanged() end
  return k
end

local function listText(tier, what)
  local names = {}
  for k = 1, min(#tier, K.MAX_LIST) do
    local c = tier[k]
    if c.q then names[#names + 1] = format("%s (id %d)", Nav.ChatName(c.q, c.name), c.q)
    else names[#names + 1] = format("%s (%s)", c.name, c.kind) end
  end
  return format("%d %s match: %s%s", #tier, what, concat(names, ", "), #tier > K.MAX_LIST and ", ..." or "")
end

-- Make NOW the way to quest q (an id or a name): mode nil (what is next for it: its giver, with the quests
-- before it, else its objectives or hand-in), "start", "objective" or "turnin". -> true, text or false, why.
function Goto.Quest(q, mode)
  local id, why, tier = Goto.FindQuest(q)
  if not id then
    if tier then return false, listText(tier, "quests") .. " - /dr goto quest <id>" end
    return false, why
  end
  local defs, w = Goto.QuestDefs(id, mode)
  if not defs then return false, w end
  return Goto.Insert(defs, Nav.ChatName(id, questName(id)))
end

-- Make NOW a place: a town, a dungeon entrance, a zone, coordinates. -> true, text or false, why.
function Goto.Place(text)
  local def, why, tier = Goto.PlaceDef(text)
  if not def then
    if tier then return false, listText(tier, "places") .. " - type more of the name" end
    return false, why
  end
  def.note = "you asked: /dr goto " .. tostring(text)
  return Goto.Insert({ def }, def.name)
end

local MODES = { quest = "quest", q = "quest", start = "start", giver = "start", accept = "start",
  turnin = "turnin", ["turn-in"] = "turnin", handin = "turnin", ["hand-in"] = "turnin",
  objective = "objective", objectives = "objective", obj = "objective" }

-- /dr goto <place | quest <q> | start <q> | objective <q> | turnin <q> | clear> (a number: Events.lua's step jump)
function Goto.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  if rest == "" then
    say("usage: /dr goto <step number | place [x y] | npc | here (the map's cursor or pin) | quest <name or id> | "
      .. "objective <quest> | turnin <quest> | clear>")
    return
  end
  local word, arg = rest:match("^(%S+)%s+(.+)$")
  local mode = word and MODES[word:lower()]
  local ok, text
  if rest:lower() == "clear" or rest:lower() == "off" then
    local k = Goto.Clear()
    say(k > 0 and format("goto: %d step%s taken out", k, k == 1 and "" or "s") or "goto: nothing to take out")
    return
  elseif mode then
    ok, text = Goto.Quest(arg, mode ~= "quest" and mode or nil)
  elseif Goto.PINS and Goto.PINS[norm(rest)] then
    ok, text = Goto.Place(rest)
  else
    -- a place, unless only a quest's name matches (better)
    local places = Goto.Places((splitCoords(rest)))
    local ps = 0
    for _, c in ipairs(places) do ps = max(ps, c.score) end
    local qs = 0
    if ps < 3 then for _, c in ipairs(Goto.Quests(rest)) do qs = max(qs, c.score) end end
    if qs > ps then ok, text = Goto.Quest(rest) else ok, text = Goto.Place(rest) end
  end
  say(ok and text or ("goto: " .. tostring(text)))
  if ok then Nav:UpdateArrow(true) end
end
