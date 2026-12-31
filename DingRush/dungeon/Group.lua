-- DingRush: group opportunities (#70): group and elite quests in the log or on the route ahead, offered as a tip row
-- when someone in chat names them or friendly players are at the camp, priced with a party.
-- Every unit or chat value goes through DR.Plain (secret in combat); handlers run under DR.Safe.

local _, DR = ...

local G = {}
DR.Group = G

local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall

local K = {
  WINDOW = 300,  -- s: the "people looking" count
  NEAR_WINDOW = 120,  -- s: a friendly player seen nearby counts this long
  NEAR_MIN = 2,  -- nearby players that make an offer at a group quest's camp (nobody in chat)
  NEAR_LEVELS = 5,  -- ... within this many levels of you
  HERE_YD = 500,  -- "at the camp": the quest's route area this close
  SCAN_SEC = 5,
  WATCH_SEC = 15,
  OFFER_SEC = 2,
  KEY_MIN = 5,  -- shorter keys match too much
  DELETE_MIN = 8,  -- keys this long also match with one inner letter missing
  FORM_SEC = 90,  -- forming up once someone answers
  TRAVEL_SEC = 60,  -- walk to the camp when its place is unknown
  DISMISS_SEC = 900,
  POST_SEC = 60,  -- the same LFG post or whisper at most once a minute
  SEC_PER_KILL = 30,  -- solo kill cycle without a route model (Waste's value) ...
  ELITE_MUL = 2.5,  -- ... times this for an elite
  DROP_PRIOR = 0.35,  -- an item's drop chance when the quest gives none (#261)
}
G.K = K
local XP_RATE = DR.Model.K.GROUP_XP -- vmangos xp_in_group_rate
local DOT = " \194\183 "

G.hits = {}       -- q -> { [poster] = { name, full, t, level, chan, text } }
G.near = {}       -- name -> { t, level }
G.levels = {}     -- lower-case name -> level (nameplates, target, mouseover, party)
G.dismissed = {}  -- q -> GetTime() of the right-click
G.sent = {}       -- "w:<q>:<name>" / "lfg:<q>" -> GetTime()

local plain = DR.U.call

local function now() return GetTime and GetTime() or 0 end

-- "Gath'Ilzogg's Head" -> "gathlzogshead": links and colours out, lower case, i and 1 as l, letters and digits only, a run of
-- one letter as one; so "[29:Archibald Stonethistle]: Gathllzogs head" names Gath'Ilzogg.
function G.Norm(s)
  if type(s) ~= "string" then return "" end
  s = s:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  s = s:lower():gsub("[i1]", "l"):gsub("[^%w]", "")
  local n
  repeat s, n = s:gsub("(%a)%1", "%1") until n == 0 -- "zogg" -> "zog" (a Lua pattern can't repeat %1)
  return s
end

-- Match keys for names (quest title, target, objective item): "WANTED:" and quotes dropped, at
-- least KEY_MIN letters; a key ending in s also without it; DELETE_MIN+ letters also with each
-- inner letter left out (a typo that drops one).
function G.Keys(names)
  local out, seen = {}, {}
  local function add(k)
    if #k >= K.KEY_MIN and not seen[k] then seen[k] = true; out[#out + 1] = k end
  end
  for _, n in ipairs(names or {}) do
    if type(n) == "string" then
      n = n:gsub("^%s*[Ww][Aa][Nn][Tt][Ee][Dd]%s*:%s*", ""):gsub("[\"]", "")
      local k = G.Norm(n)
      add(k)
      if k:sub(-1) == "s" then add(k:sub(1, -2)) end
      if #k >= K.DELETE_MIN then
        for i = 2, #k - 1 do add(k:sub(1, i - 1) .. k:sub(i + 1)) end
      end
    end
  end
  return out
end

-- The first key the text contains, or nil.
function G.Match(text, keys)
  local m = type(text) == "string" and G.Norm(text) or ""
  if m == "" then return nil end
  for _, k in ipairs(keys or {}) do
    if m:find(k, 1, true) then return k end
  end
  return nil
end

---------------------------------------------------------------------------
-- Which quests: group or elite, in the log or on the route ahead
---------------------------------------------------------------------------
local function dbGet(name, id, field)
  local D = DR.Data.DB(name)
  if not (type(D) == "table" and D.Get and id) then return nil end
  local ok, v = pcall(D.Get, id, field)
  return ok and v or nil
end

local function routeQuest(Nav, q)
  local r = Nav and Nav.route
  return r and type(r.quests) == "table" and r.quests[q] or nil
end

-- Elite targets of q from QuestieDB: kill objectives and item droppers of rank 1-3 (elite, rare
-- elite, boss). -> { {id, name} }
local function eliteTargets(q)
  local o = dbGet("QuestDB", q, "objectives")
  local out = {}
  if type(o) ~= "table" then return out end
  local function try(id)
    id = tonumber(id)
    if not id or id <= 0 then return end
    local rank = tonumber(dbGet("NpcDB", id, "rank")) or 0
    if rank >= 1 and rank <= 3 then
      local n = dbGet("NpcDB", id, "name")
      out[#out + 1] = { id = id, name = type(n) == "string" and n or nil }
    end
  end
  for _, m in pairs(type(o[1]) == "table" and o[1] or {}) do
    if type(m) == "table" then try(m[1]) end
  end
  for _, it in pairs(type(o[3]) == "table" and o[3] or {}) do
    local drops = type(it) == "table" and dbGet("ItemDB", it[1], "npcDrops")
    for _, n in pairs(type(drops) == "table" and drops or {}) do try(n) end
  end
  return out
end

-- Objective labels of a quest in the log: "Gath'Ilzogg's Head: 0/1" -> "Gath'Ilzogg's Head".
local function objectiveNames(q)
  local out = {}
  local f = C_QuestLog and C_QuestLog.GetQuestObjectives
  local ok, objs = pcall(function() return f and f(q) end)
  for _, o in ipairs(ok and type(objs) == "table" and objs or {}) do
    local t = type(o) == "table" and DR.Plain(o.text)
    if type(t) == "string" and t ~= "" then
      t = t:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub(":?%s*%d+%s*/%s*%d+%s*$", ""):gsub("%s+slain$", "")
      out[#out + 1] = t
    end
  end
  return out
end

local function partySize()
  local R = DR.Router
  if R and R.PartySize then
    local ok, n = pcall(R.PartySize, R)
    if ok and n then return n end
  end
  local n = plain(GetNumGroupMembers) or 0
  return max(1, min(5, floor(tonumber(n) or 0)))
end
G.PartySize = partySize

-- (differs on purpose: takes the Nav object, which tests replace)
local function myLevel(Nav)
  if Nav and Nav.MyLevel then
    local ok, l = pcall(Nav.MyLevel)
    if ok and tonumber(l) then return tonumber(l) end
  end
  return tonumber(plain(UnitLevel, "player")) or 1
end

-- The party quest q needs: the route's quests[q].group, the log's suggestedGroup (#1429: of a group quest; known: it is
-- one), an elite target or a route objective flagged group (a duo); nil for a solo quest.
local function groupNeed(Nav, q, info, elites, known)
  local need = 0
  local qi = routeQuest(Nav, q)
  local g = type(qi) == "table" and tonumber(qi.group) or nil
  if g and g >= 2 then need = g end
  local sg = info and tonumber(DR.Plain(info.suggestedGroup)) or nil
  local W, T = DR.Waits, DR.Replan and DR.Replan.Tagged
  if sg and sg >= 2 and (known or need >= 2 or W.IsGroup(q, T and T(q)) or W.Targets(q).elite) then
    need = max(need, sg)
  end
  if need == 0 and #elites > 0 then need = 2 end
  if need == 0 and type(qi) == "table" and type(qi.obj) == "table" then
    for _, o in ipairs(qi.obj) do if type(o) == "table" and o.group then need = 2 end end
  end
  if need < 2 then return nil end
  return min(5, floor(need))
end

local function stripWanted(t)
  return (tostring(t or ""):gsub("^%s*[Ww][Aa][Nn][Tt][Ee][Dd]%s*:%s*", ""):gsub("[\"]", ""))
end

local function routeArea(Nav, q)
  local qi = routeQuest(Nav, q)
  local R = DR.Router
  if not (type(qi) == "table" and type(qi.obj) == "table" and R and R.AreaById) then return nil end
  for _, o in ipairs(qi.obj) do
    local a = type(o) == "table" and R:AreaById(o.area)
    if a then return a, tonumber(o.area) end
  end
  return nil
end

local function entry(Nav, q, info, title)
  local elites = eliteTargets(q)
  local need = groupNeed(Nav, q, info, elites)
  if not need then return nil end
  -- #233 (M5): the elite setting "solo" drops a quest that needs a group only for its elite target (advice only)
  if #elites > 0 and DR.Pref and DR.Pref("elite") == "solo" and not groupNeed(Nav, q, info, {}, true) then return nil end
  title = title or (Nav.QuestName and Nav.QuestName(q)) or ("quest " .. q)
  local names = { title }
  local target = elites[1] and elites[1].name or nil
  for _, e in ipairs(elites) do if e.name then names[#names + 1] = e.name end end
  for _, n in ipairs(objectiveNames(q)) do names[#names + 1] = n end
  local qi = routeQuest(Nav, q)
  local a, aid = routeArea(Nav, q)
  return { q = q, title = title, target = target or stripWanted(title), keys = G.Keys(names), need = need,
    area = a, areaId = aid, gate = type(qi) == "table" and tonumber(qi.gate) or nil,
    level = info and tonumber(DR.Plain(info.level)) or (type(qi) == "table" and tonumber(qi.level)) or nil,
    inLog = info ~= nil }
end

-- Group and elite quests in the log or on the route ahead (60 steps): q -> { q, title, target, keys, need, area,
-- areaId, gate, level, inLog }, cached WATCH_SEC.
function G:Watch(Nav)
  local t = now()
  if self.watch and self.watchNav == Nav and t - (self.watchT or -1e9) < K.WATCH_SEC then return self.watch end
  local out = {}
  local QL = C_QuestLog
  if Nav and QL and QL.GetInfo then
    local infos = DR.QuestLogInfos() -- #177: kept per quest log change
    for k = 1, infos.n do
      local info = infos[k]
      local q = info and tonumber(DR.Plain(info.questID))
      if q and q > 0 and not DR.Plain(info.isHeader) and not DR.Plain(info.isHidden) then
        local done = QL.IsComplete and QL.IsComplete(q)
        if not done then
          local ok, e = pcall(entry, Nav, q, info, DR.Plain(info.title))
          if not ok then DR:Error("group watch", e) elseif e then out[q] = e end
        end
      end
    end
  end
  -- group quests on the route ahead that aren't in the log yet
  local steps, i = Nav and Nav.steps, nil
  if steps and Nav.Current then
    local ok, _, ci = pcall(Nav.Current, Nav)
    i = ok and tonumber(ci) or 1
    for j = i, min(#steps, i + 60) do
      local s = steps[j]
      local q = type(s) == "table" and tonumber(s.q)
      if q and q > 0 and not out[q] and (s.type == "ACCEPT" or s.type == "COMPLETE")
        and not (Nav.TurnedIn and Nav.TurnedIn(q)) then
        local qi = routeQuest(Nav, q)
        if type(qi) == "table" and (tonumber(qi.group) or 0) >= 2 then
          local ok2, e = pcall(entry, Nav, q, nil, s.name)
          if ok2 and e then out[q] = e end
        end
      end
    end
  end
  self.watch, self.watchNav, self.watchT = out, Nav, t
  return out
end

function G:Forget() self.watchT, self.offerT = nil, nil end

---------------------------------------------------------------------------
-- Signals
---------------------------------------------------------------------------
local CHAN_SHORT = { SAY = "Say", YELL = "Yell" }

-- A chat line (any channel, Say, Yell) naming a watched quest: a hit per such quest; returns one of them.
-- CHAT_MSG_CHANNEL: text, author, language, channelName, author2, flags, zoneChannelID, channelIndex,
-- channelBaseName, languageID, lineID, guid. Say and Yell: the same first two.
function G:OnChat(kind, text, author, _, chanName, _, _, _, _, chanBase)
  text, author = DR.Plain(text), DR.Plain(author)
  if type(text) ~= "string" or type(author) ~= "string" or author == "" then return nil end
  local full = author:gsub("^%d+:", "")
  local lvl = tonumber(author:match("^(%d+):"))           -- a chat addon's "29:Name"
  local short = full:gsub("%-.*$", "")
  local me = plain(UnitName, "player")
  if short == "" or short == me then return nil end
  if plain(UnitInParty, short) or plain(UnitInRaid, short) then return nil end
  local m = G.Norm(text)
  -- selling, not looking (#96: Norm turns "selling" into "selng", so test the raw words)
  if m == "" or m:find("^wts") or text:lower():find("%f[%a]sell") then return nil end
  lvl = lvl or tonumber(text:lower():match("lvl%s*(%d%d?)")) or tonumber(text:lower():match("level%s*(%d%d?)"))
    or self.levels[short:lower()]
  local Nav = DR.Nav
  local watch = self:Watch(Nav)
  local chan = CHAN_SHORT[kind] or DR.Plain(chanBase) or DR.Plain(chanName) or "chat"
  if type(chan) ~= "string" or chan == "" then chan = "chat" end
  chan = chan:gsub("%s*%-.*$", "")                         -- "General - Redridge Mountains" -> "General"
  local t, hit = now(), nil
  for q, w in pairs(watch) do
    local k
    for _, key in ipairs(w.keys) do
      if m:find(key, 1, true) then k = key break end
    end
    if k then
      self.hits[q] = self.hits[q] or {}
      self.hits[q][short] = { name = short, full = full, t = t, level = lvl, chan = chan, text = text:sub(1, 100) }
      hit = hit or q
      self.offerT = nil
    end
  end
  return hit
end

-- Distinct posters for q in the last WINDOW s (older hits are dropped) and the newest one.
function G:Count(q, t)
  t = t or now()
  local h = self.hits[q]
  if not h then return 0, nil end
  local n, newest = 0, nil
  for name, e in pairs(h) do
    if t - e.t > K.WINDOW then h[name] = nil
    else
      n = n + 1
      if not newest or e.t > newest.t then newest = e end
    end
  end
  return n, newest
end

-- Friendly players on nameplates, target and mouseover (not in your party), with their levels.
function G:Scan(t)
  t = t or now()
  if InCombatLockdown and InCombatLockdown() then return 0 end
  local me = plain(UnitName, "player")
  local n = 0
  local function take(name, level, party, hostile)
    if type(name) ~= "string" or name == "" or name == me or party or hostile then return end
    level = tonumber(level)
    self.near[name] = { t = t, level = level }
    if level and level > 0 then self.levels[name:lower()] = level end
    n = n + 1
  end
  for _, p in ipairs(DR.Plates and DR.Plates() or {}) do
    if p.player then take(p.name, p.level, p.party, p.hostile) end
  end
  for _, u in ipairs({ "target", "mouseover" }) do
    if plain(UnitExists, u) and plain(UnitIsPlayer, u) then
      take(plain(UnitName, u), plain(UnitLevel, u), plain(UnitInParty, u) or plain(UnitInRaid, u),
        plain(UnitCanAttack, "player", u))
    end
  end
  return n
end

-- Friendly players seen in the last NEAR_WINDOW s within NEAR_LEVELS of level pl (any level without pl).
function G:NearCount(t, pl)
  t = t or now()
  local n = 0
  for name, e in pairs(self.near) do
    if t - e.t > K.NEAR_WINDOW then self.near[name] = nil
    elseif not (pl and e.level and e.level > 0) or math.abs(e.level - pl) <= K.NEAR_LEVELS then n = n + 1 end
  end
  return n
end

---------------------------------------------------------------------------
-- Pricing with a party (#62's rules, tools/cost.py)
---------------------------------------------------------------------------
function G.Share(n) n = max(1, min(5, floor(n or 1))); return XP_RATE[n] / n end
function G.Speed(n) n = max(1, min(5, floor(n or 1))); return 1 + 0.8 * (n - 1) end
local function bonus(n) return n >= 3 and 3 or (n == 2 and 2 or 0) end

-- { xp, sec, n, kills } for quest w with a party of n: the party kills 1 + 0.8 (n - 1) times faster at its level
-- bonus (+2 duo, +3 trio), each member gets xp_in_group_rate(n) / n of the kill XP, quest XP is whole; plus FORM_SEC
-- to form up and the walk to the camp.
function G:Price(Nav, w, n)
  n = max(2, min(5, floor(n or w.need or 2)))
  local pl = myLevel(Nav)
  local r = Nav and Nav.route
  local R = DR.RouterOn and DR.RouterOn()
  local W = DR.Waste
  local qi = routeQuest(Nav, w.q)
  local qxp = (W and W.QuestXPFor and W.QuestXPFor(Nav, w.q)) or (type(qi) == "table" and tonumber(qi.xp)) or 0
  local elite = #eliteTargets(w.q) > 0 or (type(w.area) == "table" and w.area.elite)
  -- what's left: the log's objectives, else the route's
  local left = {}
  local f = C_QuestLog and C_QuestLog.GetQuestObjectives
  local objs = w.inLog and f and f(w.q) or nil
  if type(objs) == "table" and #objs > 0 then
    for k, o in ipairs(objs) do
      local h, need = tonumber(DR.Plain(o.numFulfilled)), tonumber(DR.Plain(o.numRequired))
      if h and need and need > h and not DR.Plain(o.finished) then
        left[#left + 1] = { k = k, n = need - h, need = need, kind = DR.Plain(o.type) }
      end
    end
  elseif type(qi) == "table" and type(qi.obj) == "table" then
    for k, o in ipairs(qi.obj) do
      if type(o) == "table" then left[#left + 1] = { k = k, n = tonumber(o.n) or 1, need = tonumber(o.n) or 1 } end
    end
  end
  local kills, sec, kxp = 0, 0, 0
  local share, speed = G.Share(n), G.Speed(n)
  local ml = (w.level or pl)
  for _, e in ipairs(left) do
    local spec = type(qi) == "table" and type(qi.obj) == "table" and qi.obj[e.k] or nil
    local a = type(spec) == "table" and R and R:AreaById(spec.area) or w.area
    local p = 1
    if (e.kind == "item" or (type(spec) == "table" and spec.item)) then
      p = (type(spec) == "table" and tonumber(spec.p)) or (e.need == 1 and 1) or K.DROP_PRIOR
      if p <= 0 then p = K.DROP_PRIOR end
    end
    local kk = e.n / p
    local spk = a and R and R.AtLevel and tonumber(R.AtLevel(r, a.spk, pl + bonus(n))) or nil
    spk = (spk or K.SEC_PER_KILL * (elite and K.ELITE_MUL or 1)) / speed
    local xpk = a and R and R.AtLevel and tonumber(R.AtLevel(r, a.xpk, pl)) or nil
    if not xpk and W and W.MobXP then xpk = W.MobXP(pl, floor(ml)) * (elite and 2 or 1) end
    kills = kills + kk
    sec = sec + kk * spk
    kxp = kxp + kk * (xpk or 0) * share
  end
  local travel = K.TRAVEL_SEC
  local a = w.area
  if type(a) == "table" and a.map and a.x and a.y and Nav and Nav.Vector then
    local d = Nav.Vector(a.map, a.x, a.y)
    local run = Nav.RunSpeed and Nav:RunSpeed() or 7
    if d then travel = d / max(1, run) end
  end
  local cal = R and R.CalibFor and R:CalibFor("objective") or 1
  return { xp = qxp + kxp, sec = K.FORM_SEC + travel + sec * cal, n = n, kills = kills }
end

---------------------------------------------------------------------------
-- The offer (tip row)
---------------------------------------------------------------------------
local function fmtNum(n)
  n = floor((tonumber(n) or 0) + 0.5)
  local s = tostring(n)
  local out = s:reverse():gsub("(%d%d%d)", "%1,"):reverse()
  return (out:gsub("^,", ""))
end
G.FmtNum = fmtNum
local function fmtMin(sec) return format("~%d min", max(1, floor((sec or 0) / 60 + 0.5))) end
local function fmtAge(sec)
  sec = max(0, floor(sec or 0))
  if sec < 60 then return format("%ds", sec) end
  return format("%d min", floor(sec / 60 + 0.5))
end

local function levelOK(w, pl)
  local g = w.gate or (w.level and w.level - 2) or nil
  if not g or g <= 0 then return true end
  return pl + bonus(w.need) >= g
end

local function isHere(Nav, w)
  local ok, cur = false, nil
  if Nav and Nav.Current then ok, cur = pcall(Nav.Current, Nav) end
  if ok and type(cur) == "table" and cur.q == w.q and cur.type == "COMPLETE" then return true end
  local a = w.area
  if type(a) == "table" and a.map and a.x and a.y and Nav and Nav.Vector then
    local d = Nav.Vector(a.map, a.x, a.y)
    return d ~= nil and d <= K.HERE_YD
  end
  return false
end

-- The tip row's offer { q, w, text, short, tip, poster, n, near, xp, sec, party } or nil: the quest most posters asked
-- for in the last WINDOW s (or with NEAR_MIN players at its camp). None once your party is big enough (Router's #62
-- group logic takes over) or for DISMISS_SEC after a right-click.
function G:Offer(Nav)
  local t = now()
  if self.offerT and t - self.offerT < K.OFFER_SEC and self.offerNav == Nav then return self.offer end
  self.offerT, self.offerNav = t, Nav
  self.offer = nil
  if not Nav then return nil end
  local party = partySize()
  local pl = myLevel(Nav)
  local best
  for q, w in pairs(self:Watch(Nav)) do
    local d = self.dismissed[q]
    if party < w.need and not (d and t - d < K.DISMISS_SEC) and levelOK(w, pl) then
      local n, newest = self:Count(q, t)
      local near = 0
      if n == 0 and isHere(Nav, w) then near = self:NearCount(t, pl) end
      if n > 0 or near >= K.NEAR_MIN then
        local price = self:Price(Nav, w, w.need)
        local rate = price.xp / max(1, price.sec)
        local better = not best or n > best.n or (n == best.n and near > best.near)
          or (n == best.n and near == best.near and rate > best.rate)
        if better then
          best = { q = q, w = w, n = n, near = near, newest = newest, price = price, rate = rate }
        end
      end
    end
  end
  if not best then return nil end
  self.offer = G.Text(best, t)
  return self.offer
end

-- Text, shorter forms and tooltip of an offer (pure but for the clock and the sent table).
function G.Text(b, t)
  local w, p, e = b.w, b.price, b.newest
  local pay = format("~%s XP in %s with a group", fmtNum(p.xp), fmtMin(p.sec))
  local who, short
  local whispered = e and G.sent["w:" .. b.q .. ":" .. e.name] and true or false
  if e then
    local lv = e.level and format(" (%d)", e.level) or ""
    if whispered then
      who = format("whispered %s, waiting for an invite", e.name)
    elseif b.n > 1 then
      who = format("%s%s +%d more are looking", e.name, lv, b.n - 1)
    else
      who = format("%s%s is looking", e.name, lv)
    end
    short = whispered and format("whispered %s", e.name) or format("%s looking", e.name)
  else
    who = format("%d players nearby", b.near)
    short = who
  end
  local text = format("Group up for %s: %s%s%s", w.title, who, DOT, pay)
  local forms = {
    format("Group up for %s: %s%s~%s XP in %s", w.title, short, DOT, G.FmtNum(p.xp), fmtMin(p.sec)),
    format("Group up for %s: %s", w.title, short),
    format("Group: %s%s%s", w.target, DOT, short),
    format("Group: %s", w.target),
  }
  local _, chanName = G.LFGChannel()
  local tip = {}
  if e then
    -- #82: label | value rows under the title, the quoted message as a note
    tip[#tip + 1] = { "Asked by", format("%s%s in %s, %s ago", e.name, e.level and format(" (%d)", e.level) or "",
      e.chan or "chat", fmtAge(t - e.t)) }
    if e.text and e.text ~= "" then tip[#tip + 1] = "\"" .. e.text .. "\"" end
    tip[#tip + 1] = { "Looking", format("%d for %s in the last %d min", b.n, w.target, floor(K.WINDOW / 60)) }
  else
    tip[#tip + 1] = { "Around the camp", format("%d friendly players for %s", b.near, w.target) }
  end
  tip[#tip + 1] = { format("Party of %d", p.n), format("~%s XP in %s", fmtNum(p.xp), fmtMin(p.sec)) }
  tip[#tip + 1] = "Quest XP whole, kill XP shared, forming up included"
  tip[#tip + 1] = { gap = true }
  local whisperTo = e and not whispered and e or G.NextPoster(b.q, t)
  if whisperTo then
    tip[#tip + 1] = format("|cff8cbfffClick: whisper %s \"%s\"|r", whisperTo.name, G.WhisperText(w))
  else
    tip[#tip + 1] = format("|cff8cbfffClick: post \"%s\" in %s|r", G.LFGText(w), chanName or "LookingForGroup")
  end
  tip[#tip + 1] = format("|cff8cbfffLFG button: post \"%s\" in %s|r", G.LFGText(w), chanName or "LookingForGroup")
  tip[#tip + 1] = "|cff8cbfffRight-click: not now|r"
  return { q = b.q, w = w, text = text, short = forms, tip = tip, poster = e, n = b.n, near = b.near,
    xp = p.xp, sec = p.sec, party = p.n }
end

---------------------------------------------------------------------------
-- Actions (clicks only)
---------------------------------------------------------------------------
function G.WhisperText(w) return format("inv for %s?", w.target or stripWanted(w.title)) end
function G.LFGText(w) return "LFG " .. tostring(w.title) end

-- LookingForGroup, else General, else channel 1: id, name.
function G.LFGChannel()
  local list = GetChannelList and { GetChannelList() } or {} -- id, name, disabled, id, name, ...
  local general
  for i = 1, #list, 3 do
    local id, name = tonumber(list[i]), list[i + 1]
    if id and id > 0 and type(name) == "string" then
      if name:find("^LookingForGroup") then return id, "LookingForGroup" end
      if not general and name:find("^General") then general = { id, "General" } end
    end
  end
  if general then return general[1], general[2] end
  if GetChannelName then
    local id, name = GetChannelName(1)
    id = tonumber(id)
    if id and id > 0 then return id, type(name) == "string" and (name:gsub("%s*%-.*$", "")) or "channel 1" end
  end
  return nil
end

local function send(msg, chatType, target)
  local f = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  if type(f) ~= "function" then return false end
  local ok, err = pcall(f, msg, chatType, nil, target)
  if not ok then DR:Error("group send", err) return false end
  return true
end

-- The newest poster for q that hasn't been whispered yet.
function G.NextPoster(q, t)
  local h = G.hits[q]
  local best
  for _, e in pairs(h or {}) do
    if t - e.t <= K.WINDOW and not G.sent["w:" .. q .. ":" .. e.name] and (not best or e.t > best.t) then best = e end
  end
  return best
end

function G:Whisper(offer)
  offer = offer or self.offer
  if not offer then return false end
  local t = now()
  local e = G.NextPoster(offer.q, t)
  if not e then return self:PostLFG(offer) end
  local msg = G.WhisperText(offer.w)
  if not send(msg, "WHISPER", e.full or e.name) then return false end
  G.sent["w:" .. offer.q .. ":" .. e.name] = t
  DR.Print(format("whispered %s: %s", e.name, msg))
  self.offerT = nil
  return true
end

-- "LFG <quest>" in LookingForGroup (else General), at most once a POST_SEC. A public channel needs a hardware event,
-- so this only runs from a click.
function G:PostLFG(offer)
  offer = offer or self.offer
  if not offer then return false end
  local t = now()
  local key = "lfg:" .. offer.q
  if G.sent[key] and t - G.sent[key] < K.POST_SEC then
    DR.Print("already posted a minute ago")
    return false
  end
  local id, name = G.LFGChannel()
  if not id then DR.Print("join LookingForGroup or General to post") return false end
  local msg = G.LFGText(offer.w)
  if not send(msg, "CHANNEL", id) then return false end
  G.sent[key] = t
  DR.Print(format("posted in %s: %s", name or "channel", msg))
  return true
end

-- Left: whisper the newest poster "inv for <target>?" (nobody looking: post LFG). Right: not now (DISMISS_SEC).
function G:Click(button)
  local o = self.offer
  if not o then return false end
  if button == "RightButton" then
    self.dismissed[o.q] = now()
    self.offerT = nil
    return true
  end
  return self:Whisper(o)
end

function G:Reset() self.hits, self.near, self.levels, self.dismissed, self.sent = {}, {}, {}, {}, {}; self:Forget() end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
DR:On("CHAT_MSG_CHANNEL", function(_, ...) G:OnChat("CHANNEL", ...) end)
DR:On("CHAT_MSG_SAY", function(_, ...) G:OnChat("SAY", ...) end)
DR:On("CHAT_MSG_YELL", function(_, ...) G:OnChat("YELL", ...) end)
DR:On("GROUP_ROSTER_UPDATE", function() G.offerT = nil end)
DR:On("QUEST_ACCEPTED", function() G:Forget() end)
DR:On("QUEST_REMOVED", function() G:Forget() end)
DR:On("PLAYER_LOGIN", function()
  if C_Timer and C_Timer.NewTicker then
    C_Timer.NewTicker(K.SCAN_SEC, DR.Safe("group scan", function() G:Scan() end))
  end
end)
