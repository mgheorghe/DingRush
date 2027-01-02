-- /dr rep (#841): your standings, and a focus list for one faction's reputation run through /dr only (#839): the
-- quests that reward it (RepData.lua) open to you now and the mobs whose kills give it, whichever gives more rep an
-- hour, with the rep to go and an estimate. Kept in DingRushLog.lpRep while /dr only runs its list.
local _, DR = ...
local Nav = DR.Nav
local Rep = {}
DR.Rep = Rep

local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local floor, ceil, max, min, concat, sort = math.floor, math.ceil, math.max, math.min, table.concat, table.sort
local say, hasPos = Nav._.say, Nav._.hasPos
local inLog, turnedIn, objectivesDone = Nav._.inLog, Nav._.turnedIn, Nav._.objectivesDone

local K = {
  QUEST_SEC = 300,  -- s: one rep quest of the list, travel and objectives
  KILL_SEC = 30,  -- s: one kill of a rep mob at its camp
  SHOW_KILLS = 3,  -- mobs and waiting turn-ins named in the list
  LEVELS_UP = 3,  -- levels a rep mob or quest may be above you
  JOIN_YD = 300,  -- yd: mobs whose camps are this close are one camp
}
Rep.K = K

Rep.NAMES = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
-- The value where each standing starts (Hated .. Exalted)
Rep.FLOOR = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }

local function comma(n)
  local s = tostring(floor(n + 0.5))
  local k
  repeat s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2") until k == 0
  return s
end

-- The kept standings: { [key] = { name, standing, value, min, max } } (data/RecorderRep.lua)
local function standings()
  if DR.RepSnapshot and not (type(DingRushLog.rep) == "table") then DR:RepSnapshot("rep") end
  local R = type(DingRushLog) == "table" and DingRushLog.rep
  return type(R) == "table" and type(R.f) == "table" and R.f or {}
end
Rep.Standings = standings

-- #1574: faction id's entry, one you have not met as it starts for your side (DR.RepWays), else nil
function Rep.Entry(id)
  local e = standings()[tostring(id)]
  if e then return e end
  local w = DR.RepWays and DR.RepWays[tonumber(id)]
  local v = w and w.start[tostring(UnitFactionGroup and UnitFactionGroup("player") or ""):sub(1, 1)]
  if not v then return nil end
  local st = 1
  for i, lo in ipairs(Rep.FLOOR) do if v >= lo then st = i end end
  return { w[1], st, v, Rep.FLOOR[st], Rep.FLOOR[st + 1] }
end

-- "Timbermaw Hold: Unfriendly 1,200 / 3,000"
function Rep.Line(e)
  local st, v, lo, hi = e[2], e[3], e[4] or Rep.FLOOR[e[2]] or 0, e[5]
  if not hi or hi <= lo then return format("%s: %s", tostring(e[1]), Rep.NAMES[st] or "?") end
  return format("%s: %s %s / %s", tostring(e[1]), Rep.NAMES[st] or "?", comma(v - lo), comma(hi - lo))
end

-- The focus, while /dr only runs its list ("/dr only clear" or another list ends it)
local function focus()
  local L = type(DingRushLog) == "table" and DingRushLog.lpRep
  if type(L) ~= "table" then return nil end
  local r = DR.Only.Rep()
  if r and r.key == L.key then return L end
  DingRushLog.lpRep = nil
  return nil
end
Rep.Focus = focus

local show
function Rep.Status()
  local f, keys = standings(), {}
  for k in pairs(f) do keys[#keys + 1] = k end
  if #keys == 0 then say("rep: no standings read yet (/dr selftest shows if this client has a faction API)") return end
  sort(keys, function(a, b) return tostring(f[a][1]) < tostring(f[b][1]) end)
  for _, k in ipairs(keys) do say("  " .. Rep.Line(f[k])) end
  local L = focus()
  if L and f[L.key] then
    show(L, Rep.Plan(L.key, f[L.key], L.target))
    say("  /dr rep clear ends the focus")
  end
end

-- The tip row's line while it is on
function Rep.Tip()
  local L = focus()
  local e = L and standings()[L.key]
  if not e then return nil end
  return format("Rep: %s, %s to %s, ~%d min - /dr rep for the list, /dr rep clear to stop", L.name,
    comma(max(0, Rep.FLOOR[L.target] - e[3])), Rep.NAMES[L.target], L.min or 0)
end

-- "timbermaw" | "576" -> key, entry; the name matches from its start or as a word
function Rep.Find(text)
  local f, t = standings(), tostring(text or ""):lower()
  if f[t] then return t, f[t] end
  local best
  for k, e in pairs(f) do
    local n = tostring(e[1]):lower()
    if n == t then return k, e end
    if not best and (n:find(t, 1, true) == 1 or n:find(" " .. t, 1, true)) then best = k end
  end
  if best then return best, f[best] end
  return nil
end

local function qdb(q, field)
  local D = DR.Data and DR.Data.Quests and DR.Data.Quests()
  if not (type(D) == "table" and D.Get) then return nil end
  local ok, v = pcall(D.Get, q, field)
  return ok and v or nil
end

local function classOk(q)
  local m = tonumber(qdb(q, "requiredClasses")) or 0
  if m <= 0 then return true end
  local id = UnitClass and tonumber((select(3, UnitClass("player"))))
  return not id or DR.MaskOverlaps(m, 2 ^ (id - 1))
end

-- DR.RepData lives in the GPL plugin DingRush_Rep (loaded on first use); nil when it is not installed
local function repData()
  if not DR.RepData then
    local C = _G.C_AddOns
    local load = (type(C) == "table" and C.LoadAddOn) or _G.LoadAddOn
    if type(load) == "function" then DR.Perf.Load(load, "DingRush_Rep") end
  end
  return DR.RepData
end

-- Required standings {faction, value} against the kept values: at least lo, below hi. A lo of 1 is Neutral itself (0):
-- the Thorium Brotherhood's first turn-ins have it, and everyone starts there.
local function repOk(lo, hi, f)
  if type(lo) == "table" and tonumber(lo[1]) then
    local e = f[tostring(lo[1])] or Rep.Entry(lo[1])
    local need = tonumber(lo[2]) or 0
    if not e or e[3] < (need == 1 and 0 or need) then return false end
  end
  if type(hi) == "table" and tonumber(hi[1]) then
    local e = f[tostring(hi[1])] or Rep.Entry(hi[1])
    if e and e[3] >= (tonumber(hi[2]) or 0) then return false end
  end
  return true
end

-- A required profession {skill line, value}; a line that is no profession counts as not met
local function skillOk(req)
  if type(req) ~= "table" or not tonumber(req[1]) then return true end
  local Live = DR.Live
  local name = Live and Live._ and Live._.PROF_LINE and Live._.PROF_LINE[tonumber(req[1])]
  if not name then return false end
  if not Live.profs and Live.ReadSkills then pcall(Live.ReadSkills, Live) end
  for _, p in ipairs(Live.profs or {}) do
    if p.name == name then return (tonumber(p.rank) or 0) >= (tonumber(req[2]) or 0) end
  end
  return false
end

local function known(q) return inLog(q) or turnedIn(q) end
local function qnum(q, field) return tonumber(qdb(q, field)) or 0 end

-- Another quest closed q: the next in its chain, one it excludes, the quest it is a breadcrumb of
local function closed(q)
  for _, field in ipairs({ "nextQuestInChain", "breadcrumbForQuestId" }) do
    local x = qnum(q, field)
    if x ~= 0 and known(x) then return true end
  end
  local excl = qdb(q, "exclusiveTo")
  for _, x in pairs(type(excl) == "table" and excl or {}) do if type(x) == "number" and known(x) then return true end end
  local by, till, with = qnum(q, "disabledByQuest"), qnum(q, "availableUntilCompleted"), qnum(q, "availableStartingWith")
  return by ~= 0 and inLog(by) or till ~= 0 and turnedIn(till) or with ~= 0 and not known(with) or false
end

local NOT_ALONE = { raid = true, dungeon = true, group = true, pvp = true }
-- A dungeon, raid, group, battleground or event quest: no place in a list worked alone
local function elsewhere(q)
  local R, W, D = DR.Replan, DR.Waste, repData()
  if D and D.n and D.n[q] then return true end
  local sorted, X = qnum(q, "zoneOrSort"), R and R._ or {}
  if R and R.EVENT_SORT and R.EVENT_SORT[sorted] then return true end
  if X.tagged and NOT_ALONE[X.tagged(q) or ""] then return true end
  if X.pvpQuest and X.pvpQuest(q, { sort = sorted }) then return true end
  return W and W._ and W._.dungeonZone and W._.dungeonZone(sorted) or false
end

-- May you take q now: level, race, class, profession, standings, the quests before it (r: a repeatable turn-in; chain:
-- the quests before it may still be to do; inside: its work may be in a dungeon)
local function open(q, r, f, lv, chain, inside)
  if inLog(q) then return true end
  if turnedIn(q) and not r then return false end
  if not (qdb(q, "name") or Nav.names[q]) then return false end
  local top = qnum(q, "requiredMaxLevel")
  if qnum(q, "requiredLevel") > lv or (top > 0 and lv > top) then return false end
  if not r and qnum(q, "questLevel") > lv + K.LEVELS_UP then return false end
  local G, X = DR.Goto, DR.Replan and DR.Replan._ or {}
  if not classOk(q) or (G and G.RaceOk and not G.RaceOk(q)) or not skillOk(qdb(q, "requiredSkill")) then return false end
  if not repOk(qdb(q, "requiredMinRep"), qdb(q, "requiredMaxRep"), f) then return false end
  if qnum(q, "requiredSpell") ~= 0 or qnum(q, "requiredSpecialization") ~= 0 or qdb(q, "requiredRanks") then return false end
  local gates = qdb(q, "gates")
  if type(gates) == "table" and X.gateState and X.gateState(gates, lv) == false then return false end
  if closed(q) or not inside and elsewhere(q) then return false end
  if chain or not (G and G.Chain) then return true end
  local before, shut = G.Chain(q)
  return #before == 0 and not shut
end
function Rep.Open(q, inside) return open(q, true, standings(), Nav.MyLevel(), true, inside) end -- (#1574: a turn-in, its chain to do or done)
function Rep.OpenOnce(q) return open(q, false, standings(), Nav.MyLevel(), true) end

local function herePt()
  local m, x, y = DR.Pos()
  return m and x and y and { map = m, x = x, y = y } or nil
end

-- The seconds q takes: only its hand-in left, there and back; else the estimate
local function questSec(q, ready, here)
  local t = ready and Nav.QuestieTurnin and Nav.QuestieTurnin(q)
  if t and hasPos(t) and here then return max(K.KILL_SEC, 2 * DR.Only.LegSec(here, t)) end
  return K.QUEST_SEC
end
function Rep.HandInSec(q) return questSec(q, true, herePt()) end

-- The quests of RepData for faction id that you can do now, most rep an hour first: { q, rep (all its turn-ins now),
-- sec, rate }, a repeatable also { item, need, have, each }; and the repeatables whose items are not in the bags yet
function Rep.Quests(id)
  local D, f, lv, here = repData(), standings(), Nav.MyLevel(), herePt()
  local out, wait = {}, {}
  for q, rep in pairs(D and D.q and D.q[id] or {}) do
    local r = D.r and D.r[q]
    if rep > 0 and open(q, r, f, lv) then
      local e = { q = q, rep = rep }
      if r then
        e.item, e.need, e.have, e.each = r[1], r[2], GetItemCount and GetItemCount(r[1]) or 0, rep
        e.rep = rep * floor(e.have / e.need)
      end
      e.sec = questSec(q, r or (inLog(q) and objectivesDone(q)), here)
      e.rate = e.rep / e.sec
      local l = e.rep > 0 and out or wait
      l[#l + 1] = e
    end
  end
  local function order(a, b)
    if a.rate ~= b.rate then return a.rate > b.rate end
    local la, lb = inLog(a.q) and 1 or 0, inLog(b.q) and 1 or 0
    if la ~= lb then return la > lb end
    return a.q < b.q
  end
  sort(out, order)
  sort(wait, function(a, b) if a.each ~= b.each then return a.each > b.each end return a.q < b.q end)
  return out, wait
end

-- The mobs whose kills give faction id at standing st: { npc, rep, upto (the last standing they give it at) }
function Rep.Kills(id, st)
  local D, out = repData(), {}
  for npc, k in pairs(D and D.k and D.k[id] or {}) do
    if k[1] > 0 and st <= k[2] then out[#out + 1] = { npc = npc, rep = k[1], upto = k[2] } end
  end
  sort(out, function(a, b) if a.rep ~= b.rep then return a.rep > b.rep end return a.npc < b.npc end)
  return out
end

local BG_MAP = { [1459] = true, [1460] = true, [1461] = true }
-- The camps of those mobs you can fight alone: { map, x, y, npc, mobs, rep, upto }, led by the mob with the most
-- spawns there (Plan.K.campSpawns or more: a named mob is no camp, it only joins one). kills: as Rep.Kills gives them
function Rep.CampsOf(kills)
  local V6, lv, list, out = DR.Replan and DR.Replan.V6, Nav.MyLevel(), {}, {}
  if not (V6 and V6.CampsOf) then return out end
  for _, k in ipairs(kills) do
    local lo, hi, elite, hostile = V6.MobInfo(k.npc)
    if lo and hostile and not elite and hi <= lv + K.LEVELS_UP then
      for _, c in ipairs(V6.CampsOf(k.npc)) do
        if not BG_MAP[c.spot.map] then list[#list + 1] = { k = k, spot = c.spot, n = c.n } end
      end
    end
  end
  sort(list, function(a, b)
    if a.n ~= b.n then return a.n > b.n end
    if a.k.npc ~= b.k.npc then return a.k.npc < b.k.npc end
    return a.spot.map < b.spot.map
  end)
  for _, c in ipairs(list) do
    local home
    for _, o in ipairs(out) do
      local d = o.map == c.spot.map and Nav.PointDistance(o, c.spot)
      if d and d <= K.JOIN_YD then home = o break end
    end
    if home then home.mobs[#home.mobs + 1] = c.k.npc
    elseif c.n >= DR.Plan.K.campSpawns then
      out[#out + 1] = { map = c.spot.map, x = c.spot.x, y = c.spot.y, npc = c.k.npc, mobs = { c.k.npc }, rep = c.k.rep,
        upto = c.k.upto }
    end
  end
  return out
end

function Rep.Camps(id, st) return Rep.CampsOf(Rep.Kills(id, st)) end

-- #1574: the nearest camp of these mobs (the farm of a turn-in's item), sec the way there, or nil
function Rep.FarmCamp(mobs)
  local kills, here, best = {}, herePt(), nil
  for _, npc in ipairs(mobs) do kills[#kills + 1] = { npc = npc, rep = 1, upto = #Rep.NAMES } end
  for _, c in ipairs(Rep.CampsOf(kills)) do
    c.sec = here and DR.Only.LegSec(here, c, true) or 0
    if not best or c.sec < best.sec then best = c end
  end
  return best
end

-- The camp that gives the most of toGo rep an hour, the way there counted. -> camp with sec (the way) and room (the
-- rep it can give before it stops), or nil
function Rep.BestCamp(id, e, toGo)
  local here, best, bestRate = herePt(), nil, 0
  for _, c in ipairs(Rep.Camps(id, e[2])) do
    local stop = Rep.FLOOR[c.upto + 1]
    c.room = stop and max(0, stop - e[3]) or math.huge
    c.sec = here and DR.Only.LegSec(here, c, true) or 0
    local got = min(toGo, c.room)
    local rate = got / max(1, c.sec + ceil(got / c.rep) * K.KILL_SEC)
    if rate > bestRate then best, bestRate = c, rate end
  end
  return best
end

-- The plan to reach standing target: the quests that pay at least what the kills do an hour (the others only for
-- what the kills can't give), then kills. short: rep nothing known gives now
function Rep.Plan(key, e, target)
  local id, toGo = tonumber(key), max(0, (Rep.FLOOR[target] or 0) - e[3])
  local qs, wait = Rep.Quests(id)
  local camp = toGo > 0 and Rep.BestCamp(id, e, toGo) or nil
  local picked, got, sec = {}, 0, 0
  local room, killRate = camp and camp.room or 0, camp and camp.rep / K.KILL_SEC or 0
  for _, x in ipairs(qs) do
    if got >= toGo or #picked >= DR.Only.K.MAX_IDS then break end
    if x.rate >= killRate or toGo - got > room then
      picked[#picked + 1] = x
      got, sec = got + x.rep, sec + x.sec
    end
  end
  local rest = max(0, toGo - got)
  local nKill = camp and ceil(min(rest, room) / camp.rep) or 0
  if nKill > 0 then sec = sec + camp.sec + nKill * K.KILL_SEC end
  return { quests = picked, wait = wait, camp = nKill > 0 and camp or nil, toGo = toGo, questRep = got, nKill = nKill,
    short = max(0, rest - room), min = ceil(sec / 60) }
end

local function npcName(n)
  local N = DR.Data and DR.Data.DB and DR.Data.DB("NpcDB")
  local ok, v = pcall(function() return N and N.Get and N.Get(n, "name") end)
  return ok and v or ("npc " .. n)
end

local function stopText(upto) return upto < #Rep.NAMES and ", stops at " .. Rep.NAMES[upto + 1] or "" end
local function mobNames(camp)
  local t = {}
  for i = 1, min(K.SHOW_KILLS, #camp.mobs) do t[i] = npcName(camp.mobs[i]) end
  return concat(t, ", ")
end

show = function(L, p)
  local time = p.short == 0 and format(", ~%d min", p.min) or p.min > 0 and format(", ~%d min for the part known", p.min) or ""
  say(format("rep: %s to %s: %s rep to go%s", L.name, Rep.NAMES[L.target], comma(p.toGo), time))
  local function bags(x) return format("%d of %d %s in the bags", x.have, x.need, Nav._.itemName(x.item)) end
  for _, x in ipairs(p.quests) do
    say(format("  quest %s (id %d): +%d%s", Nav.ChatName(x.q, Nav.QuestName(x.q)), x.q, x.each or x.rep,
      x.item and " each, repeatable: " .. bags(x) or ""))
  end
  if p.camp then
    say(format("  kill %s: +%d each%s (~%d kills)", mobNames(p.camp), p.camp.rep, stopText(p.camp.upto), p.nKill))
  end
  for i = 1, min(K.SHOW_KILLS, #p.wait) do
    local x = p.wait[i]
    say(format("  later, repeatable %s (id %d): +%d each, %s", Nav.ChatName(x.q, Nav.QuestName(x.q)), x.q, x.each, bags(x)))
  end
  if p.short > 0 then say(format("  %s rep more than the quests and kills open to you now give", comma(p.short))) end
end

local function finish(text)
  local mine = focus() ~= nil
  DingRushLog.lpRep = nil
  say(text)
  if mine and DR.Only.Active() then DR.Only.Clear() end
  return true
end

-- rep = {key, target}: its standing is reached (#841)
function Rep.Reached(rep)
  local e = standings()[rep.key]
  return e ~= nil and e[2] >= rep.target
end

-- The grind step of rep = {key, target, upto}: the best camp now, done at the target or where its mobs stop giving
function Rep.GrindStep(rep)
  local e = standings()[rep.key]
  if not e or not rep.upto or Rep.Reached(rep) then return nil end
  local c = Rep.BestCamp(tonumber(rep.key), e, max(1, Rep.FLOOR[rep.target] - e[3]))
  if not c then return nil end
  local till = min(rep.target, c.upto + 1)
  return { type = "GRIND", name = npcName(c.npc), mobs = c.mobs, radius = 80, rep = { rep.key, till, c.rep }, lpOnly = true,
    note = format("%s rep until %s", tostring(e[1]), Rep.NAMES[till]), map = c.map, x = c.x, y = c.y }
end

-- A rep grind's line: "1,330 rep to Neutral (~266 kills)"; s.rep = {key, target, rep a kill}
function Rep.GrindText(s)
  local e = standings()[s.rep[1]]
  local left = e and Rep.FLOOR[s.rep[2]] - e[3] or 0
  if left <= 0 then return nil end
  local each = tonumber(s.rep[3])
  return format("%s rep to %s", comma(left), Rep.NAMES[s.rep[2]]) .. (each and format(" (~%d kills)", ceil(left / each)) or "")
end

-- Reached the target: "rep: Timbermaw Hold Neutral reached". -> true when it ended
function Rep.Check()
  local L = focus()
  if not (L and Rep.Reached(L)) then return false end
  return finish(format("rep: %s %s reached", L.name, Rep.NAMES[L.target]))
end

-- Plan p as /dr only's list: the ids and {key, target, upto (of the camp; nil without kills)}
local function list(L, p)
  local ids = {}
  for _, x in ipairs(p.quests) do
    ids[#ids + 1] = x.q
    if x.item then Nav.turned[x.q] = nil end -- a repeatable handed in this session can be done again
  end
  L.min = p.min
  return ids, { key = L.key, target = L.target, upto = p.camp and p.camp.upto or nil }
end

local waiting = false -- a new list waits for the end of the fight
-- The standing or the bags changed: a quest opened, turn-in items are enough, the list is done, the mobs stopped
function Rep.Refresh()
  local L = focus()
  local e = L and standings()[L.key]
  if not e or Rep.Check() then return end
  local p, R, had, left, new = Rep.Plan(L.key, e, L.target), DR.Only.Rep(), {}, false, false
  L.min = p.min
  for _, q in ipairs(DR.Only.Ids() or {}) do
    had[q] = true
    if not turnedIn(q) then left = true end
  end
  for _, x in ipairs(p.quests) do if not had[x.q] or turnedIn(x.q) then new = true end end
  local upto = p.camp and p.camp.upto or nil
  if not new and upto == R.upto and (left or upto) then return end
  waiting = InCombatLockdown and InCombatLockdown() and true or false
  if waiting then return end
  if #p.quests == 0 and not upto then
    finish(format("rep: no quest or kill open to you now gives more %s (%s to go): focus ended", L.name, comma(p.toGo)))
    return
  end
  show(L, p)
  DR.Only.SetRep(list(L, p))
end
DR:On("PLAYER_REGEN_ENABLED", DR.Safe("rep list", function() if waiting then waiting = false; Rep.Refresh() end end))
function Rep.OnChange()
  local ok, err = pcall(Rep.Refresh)
  if not ok then DR:Error("rep change", err) end
end
-- The list's quests are done: read the standing once the client has it, then plan what is left
function Rep.Soon()
  C_Timer.After(DR.Recorder.K.REP_DEBOUNCE + 1, DR.Safe("rep list done", function() DR:RepSnapshot("change") end))
end

-- Start on faction text, target standing name or nil (the next one). -> true, or false, why
function Rep.Start(text, targetName)
  local key, e = Rep.Find(text)
  if not key then return false, "no faction like '" .. tostring(text) .. "' in your list - /dr rep" end
  local target = e[2] + 1
  for i, n in ipairs(Rep.NAMES) do if targetName and n:lower() == targetName:lower() then target = i end end
  if target <= e[2] or target > #Rep.NAMES then
    return false, format("%s is %s already", e[1], Rep.NAMES[e[2]] or "?")
  end
  if not tonumber(key) then return false, e[1] .. " has no faction id on this client" end
  if not repData() then return false, "the reputation data (the DingRush_Rep addon) is not installed" end
  local L = { key = key, name = e[1], target = target, t = time() }
  local p = Rep.Plan(key, e, target)
  show(L, p)
  if #p.quests == 0 and not p.camp then return false, "no quest or kill open to you now gives it, so there is no list to run" end
  local ids, rep = list(L, p)
  DingRushLog.lpRep = L
  return DR.Only.Start(ids, nil, rep)
end

-- /dr rep [clear | <faction name or id> [standing]]
function Rep.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local w = rest:lower()
  if rest == "" then Rep.Status() return end
  if w == "clear" or w == "off" then
    if not focus() then say("rep: no focus on") return end
    finish("rep: focus cleared")
    return
  end
  local text, st = rest, nil
  local last = rest:match("(%S+)$")
  for _, n in ipairs(Rep.NAMES) do
    if last and last:lower() == n:lower() and #rest > #last then text, st = rest:sub(1, #rest - #last):gsub("%s+$", ""), n end
  end
  local ok, why = Rep.Start(text, st)
  if not ok then say("rep: " .. tostring(why)) end
end
DR.commands.rep = function(rest) Rep.Command(rest) end
