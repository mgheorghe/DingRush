-- /dr rep (#841): your standings, and a focus list for one faction's reputation run through /dr only (#839): the
-- quests that reward it (RepData.lua, from cMaNGOS) open to you now, the mobs whose kills give it, rep to go and an
-- estimate. Kept per character in DingRushLog.lpRep; ends when the target standing is reached.
local _, DR = ...
local Nav = DR.Nav
local Rep = {}
DR.Rep = Rep

local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local floor, max, concat, sort = math.floor, math.max, table.concat, table.sort
local say = Nav._.say
local inLog, turnedIn = Nav._.inLog, Nav._.turnedIn

local K = {
  QUEST_SEC = 300,  -- s: one rep quest of the list, travel and objectives
  KILL_SEC = 30,  -- s: one kill of a rep mob at its camp
  SHOW_KILLS = 3,  -- mobs named in the list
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

-- The kept standings: { [key] = { name, standing, value, min, max } } (core/RecorderRep.lua)
local function standings()
  if DR.RepSnapshot and not (type(DingRushLog.rep) == "table") then DR:RepSnapshot("rep") end
  local R = type(DingRushLog) == "table" and DingRushLog.rep
  return type(R) == "table" and type(R.f) == "table" and R.f or {}
end
Rep.Standings = standings

-- "Timbermaw Hold: Unfriendly 1,200 / 3,000"
function Rep.Line(e)
  local st, v, lo, hi = e[2], e[3], e[4] or Rep.FLOOR[e[2]] or 0, e[5]
  if not hi or hi <= lo then return format("%s: %s", tostring(e[1]), Rep.NAMES[st] or "?") end
  return format("%s: %s %s / %s", tostring(e[1]), Rep.NAMES[st] or "?", comma(v - lo), comma(hi - lo))
end

function Rep.Status()
  local f, keys = standings(), {}
  for k in pairs(f) do keys[#keys + 1] = k end
  if #keys == 0 then say("rep: no standings read yet (/dr selftest names the faction API)") return end
  sort(keys, function(a, b) return tostring(f[a][1]) < tostring(f[b][1]) end)
  for _, k in ipairs(keys) do say("  " .. Rep.Line(f[k])) end
  local L = DingRushLog.lpRep
  if type(L) == "table" then say(format("rep: focus on %s to %s - /dr rep clear", tostring(L.name), Rep.NAMES[L.target] or "?")) end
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

-- A required standing ({faction, value}) against the kept values
local function repOk(req, f)
  if type(req) ~= "table" or not tonumber(req[1]) then return true end
  local e = f[tostring(req[1])]
  return e ~= nil and e[3] >= (tonumber(req[2]) or 0)
end

-- The quests of RepData for faction id that you can do now: { q, rep, repeat = {item, count, have} }, best rep first
function Rep.Quests(id)
  local D, f, lv = DR.RepData, standings(), Nav.MyLevel()
  local G, out = DR.Goto, {}
  for q, rep in pairs(D and D.q and D.q[id] or {}) do
    local r = D.r and D.r[q]
    local ok = rep > 0 and (r or not turnedIn(q)) and (qdb(q, "name") or Nav.names[q])
      and (tonumber(qdb(q, "requiredLevel")) or 0) <= lv and classOk(q) and (not (G and G.RaceOk) or G.RaceOk(q))
      and repOk(qdb(q, "requiredMinRep"), f)
    if ok then
      local e = { q = q, rep = rep }
      if r then e.rep_item, e.need, e.have = r[1], r[2], GetItemCount and GetItemCount(r[1]) or 0 end
      out[#out + 1] = e
    end
  end
  sort(out, function(a, b)
    local la, lb = inLog(a.q) and 1 or 0, inLog(b.q) and 1 or 0
    if la ~= lb then return la > lb end
    if a.rep ~= b.rep then return a.rep > b.rep end
    return a.q < b.q
  end)
  return out
end

-- The mobs whose kills give faction id below standing st: { npc, rep, upto }, most rep first
function Rep.Kills(id, st)
  local D, out = DR.RepData, {}
  for npc, k in pairs(D and D.k and D.k[id] or {}) do
    if k[1] > 0 and st < k[2] then out[#out + 1] = { npc = npc, rep = k[1], upto = k[2] } end
  end
  sort(out, function(a, b) if a.rep ~= b.rep then return a.rep > b.rep end return a.npc < b.npc end)
  return out
end

-- The plan to reach standing target: quests (in /dr only's order), kills, rep to go, minutes
function Rep.Plan(key, e, target)
  local id, toGo = tonumber(key), max(0, (Rep.FLOOR[target] or 0) - e[3])
  local qs, picked, got = Rep.Quests(id), {}, 0
  for _, x in ipairs(qs) do
    if got >= toGo or #picked >= DR.Only.K.MAX_IDS then break end
    if not x.rep_item or x.have >= x.need then
      picked[#picked + 1] = x
      got = got + x.rep * (x.rep_item and max(1, floor(x.have / x.need)) or 1)
    end
  end
  local kills, nKill = Rep.Kills(id, e[2]), 0
  if got < toGo and kills[1] then nKill = math.ceil((toGo - got) / kills[1].rep) end
  local sec = #picked * K.QUEST_SEC + nKill * K.KILL_SEC
  return { quests = picked, all = qs, kills = kills, toGo = toGo, questRep = got, nKill = nKill, min = math.ceil(sec / 60) }
end

local function npcName(n)
  local N = DR.Data and DR.Data.DB and DR.Data.DB("NpcDB")
  local ok, v = pcall(function() return N and N.Get and N.Get(n, "name") end)
  return ok and v or ("npc " .. n)
end

local function show(L, p)
  say(format("rep: %s to %s: %s rep to go, ~%d min", L.name, Rep.NAMES[L.target], comma(p.toGo), p.min))
  for _, x in ipairs(p.quests) do
    local bag = x.rep_item and format(", repeatable: %d of %d items in the bags", x.have, x.need) or ""
    say(format("  quest %s (id %d): +%d%s", Nav.ChatName(x.q, Nav.QuestName(x.q)), x.q, x.rep, bag))
  end
  for i = 1, math.min(K.SHOW_KILLS, #p.kills) do
    local k = p.kills[i]
    say(format("  kill %s: +%d each, until %s%s", npcName(k.npc), k.rep, Rep.NAMES[k.upto] or "?",
      i == 1 and p.nKill > 0 and format(" (~%d kills)", p.nKill) or ""))
  end
end

local function finish(text)
  DingRushLog.lpRep = nil
  say(text)
  if DR.Only.Active() then DR.Only.Clear() end
  return true
end

-- Reached the target: "rep: Timbermaw Hold Neutral reached". -> true when it ended
function Rep.Check()
  local L = DingRushLog.lpRep
  if type(L) ~= "table" then return false end
  local e = standings()[L.key]
  if e and e[2] >= L.target then return finish(format("rep: %s %s reached", L.name, Rep.NAMES[L.target])) end
  return false
end
function Rep.OnChange() pcall(Rep.Check) end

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
  local L = { key = key, name = e[1], target = target, t = time() }
  local p = Rep.Plan(key, e, target)
  DingRushLog.lpRep = L
  show(L, p)
  if #p.quests > 0 then
    local ids = {}
    for _, x in ipairs(p.quests) do ids[#ids + 1] = x.q end
    DR.Only.Start(ids)
  elseif p.kills[1] then
    say("rep: no quest for it open to you now; kill the mobs above")
  else
    say("rep: no quest or kill for it is known; its gains are learned as you play")
  end
  return true
end

-- /dr rep [clear | <faction name or id> [standing]]
function Rep.Command(rest)
  rest = tostring(rest or ""):gsub("^%s+", ""):gsub("%s+$", "")
  local w = rest:lower()
  if rest == "" then Rep.Status() return end
  if w == "clear" or w == "off" then
    if not DingRushLog.lpRep then say("rep: no focus on") return end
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
