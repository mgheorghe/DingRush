-- Dungeon quests (#217): every quest of a dungeon, done or not, for the dungeon card: its state, level and band, the
-- open prerequisites of its chain and its rewards (the one for you marked). D.QuestCard(e) is the card's model.
-- Sources: the bosses' quests, the guide's, QuestDB's quests of the dungeon's area and your log; never only the plan.
local _, DR = ...
local D = DR.Dungeon
local min, ceil = math.min, math.ceil
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
-- #153: the earlier parts' locals (D._)
local myLevel, norm, questDone, questInLog = D._.myLevel, D._.norm, D._.questDone, D._.questInLog

-- PICK_MS (#1168): the fresh reward picks one build makes (ms; the rest come on the next frames, one build each)
local K = { CHAIN_MAX = 4, SCAN_CHUNK = 300, PICK_MS = 8 }
D.QUESTS = K
local EMPTY = {}

local function qget(q, field)
  local Q = DR.Data.Quests()
  if not (type(Q) == "table" and type(Q.Get) == "function") then return nil end
  local ok, v = pcall(Q.Get, q, field)
  return ok and v or nil
end
local function list(v) return type(v) == "table" and v or EMPTY end
local function dbName(db, id)
  if not (id and type(db) == "table" and type(db.Get) == "function") then return nil end
  local ok, v = pcall(db.Get, id, "name")
  return ok and type(v) == "string" and v or nil
end

-- QuestDB's quests by dungeon area: one pass over its ids, SCAN_CHUNK a frame (a full pass is ~10k Gets); D.Dirty()
-- when it is done. nil while it runs or without QuestDB.
local scan = {}
local function scanStep()
  local s = scan
  local ids, n = s.ids, s.n
  local stop = min(n, s.k + K.SCAN_CHUNK)
  for k = s.k + 1, stop do
    local z = tonumber(qget(ids[k], "zoneOrSort"))
    if z and s.areas[z] then
      local t = s.by[z] or {}
      s.by[z] = t
      t[#t + 1] = ids[k]
    end
  end
  s.k = stop
  if stop >= n then
    s.done = true
    if D.Dirty then D.Dirty("state") end
  elseif s == scan and C_Timer and C_Timer.After then
    C_Timer.After(0, DR.Safe("dungeon quest scan", function() if s == scan then scanStep() end end))
  end
end

function D.AreaQuests(area)
  area = tonumber(area)
  local Q, d = DR.Data.Quests(), D.Data()
  if not (area and d and type(Q) == "table" and type(Q.GetAllIds) == "function") then return nil end
  local gen = DR.Data and DR.Data.gen -- the data plugin's brackets changed: its ids did
  if not (scan.db == Q and scan.dd == d and scan.gen == gen) then
    local ok, ids = pcall(Q.GetAllIds)
    if not (ok and type(ids) == "table") then return nil end
    local areas = {}
    for _, e in ipairs(d.list) do if tonumber(e.area) then areas[tonumber(e.area)] = true end end
    scan = { db = Q, dd = d, gen = gen, ids = ids, n = #ids, k = 0, by = {}, areas = areas }
    scanStep()
  end
  if not scan.done then return nil end
  return scan.by[area] or EMPTY
end

-- A quest's fixed facts (QuestDB, read once a session per QuestDB): name, levels, who gives and takes it, its
-- prerequisites, whether your race and class can take it.
local facts, factsDB = {}, nil
local function giverOf(ends)
  ends = list(ends)
  local n = dbName(_G.NpcDB, list(ends[1])[1]) or dbName(_G.ObjectDB, list(ends[2])[1])
  if n then return n end
  local item = dbName(_G.ItemDB, list(ends[3])[1])
  return item and ("from " .. item) or nil
end
local function zoneOf(spot)
  return type(spot) == "table" and spot.map and DR.ZoneName(spot.map) or nil
end
local function forMe(q, races, classes)
  local RO = DR.Data and DR.Data.World and DR.Data.World("races") -- new #145: the overrides win
  races = tonumber(RO and RO[q] or races) or 0
  if races > 0 then
    local ok, _, _, raceID = pcall(UnitRace, "player")
    if ok and tonumber(raceID) and not DR.MaskOverlaps(races, DR.RaceMask(raceID)) then return false end
  end
  classes = tonumber(classes) or 0
  if classes > 0 then
    local ok, _, _, classID = pcall(UnitClass, "player")
    classID = ok and tonumber(classID)
    if classID and not DR.MaskOverlaps(classes, 2 ^ (classID - 1)) then return false end
  end
  return true
end

local function factsOf(q)
  if factsDB ~= DR.Data.Quests() then facts, factsDB = {}, DR.Data.Quests() end
  local f = facts[q]
  if f ~= nil then return f or nil end
  local name = qget(q, "name")
  if type(name) ~= "string" then facts[q] = false return nil end
  local N = DR.Nav
  f = { name = name, level = tonumber(qget(q, "questLevel")), req = tonumber(qget(q, "requiredLevel")),
    pre1 = list(qget(q, "preQuestSingle")), preG = list(qget(q, "preQuestGroup")),
    giver = giverOf(qget(q, "startedBy")), taker = giverOf(qget(q, "finishedBy")),
    mine = forMe(q, qget(q, "requiredRaces"), qget(q, "requiredClasses")) }
  f.giverAt = N and N.QuestieStart and zoneOf(N.QuestieStart(q)) or nil
  f.takerAt = N and N.QuestieTurnin and zoneOf(N.QuestieTurnin(q)) or nil
  if f.level and f.level <= 0 then f.level = nil end
  facts[q] = f
  return f
end
D.QuestFacts = factsOf

-- State and chain
-- q's state now: "done" | "turnin" | "do" | "accept" | "chain" | "later", the reason (chain, later) and, for "chain",
-- the open prerequisites from q's own back to the chain's start ({q, name, level, state, why, who, at, obj}).
local stateOf
local function quickState(q)
  if questDone(q) then return "done" end
  if questInLog(q) then
    local N, RP = DR.Nav, DR.Replan
    if RP and RP.EnderIsPlace and RP.EnderIsPlace(q) then return "turnin" end -- #789: its only work is the ender
    return (N and N.ObjectivesDone and N.ObjectivesDone(q)) and "turnin" or "do"
  end
  return nil
end
-- #789: where a quest's objectives are: "inside", or "outside" when its work and ender are all outdoors
local function workAt(q)
  local RP = DR.Replan
  return RP and RP.QuestOutside and RP.QuestOutside(q) and "outside" or "inside"
end

local function openChain(q, f, out, seen, depth)
  if depth > K.CHAIN_MAX * 2 then return out end
  local need = {}
  if #f.pre1 > 0 then
    local met, pick = false, nil
    for _, x in ipairs(f.pre1) do
      if questDone(x) then met = true break end
      if not pick and questInLog(x) then pick = x end
    end
    if not met then
      for _, x in ipairs(f.pre1) do
        if pick then break end
        local fx = factsOf(x)
        if not fx or fx.mine then pick = x end
      end
      need[#need + 1] = pick or f.pre1[1]
    end
  end
  for _, x in ipairs(f.preG) do if not questDone(x) then need[#need + 1] = x end end
  for _, x in ipairs(need) do
    x = tonumber(x)
    if x and not seen[x] then
      seen[x] = true
      local fx = factsOf(x)
      local st, why = stateOf(x, fx, seen, depth + 1)
      local c = { q = x, name = fx and fx.name or ("quest " .. x), level = fx and fx.level, state = st, why = why }
      if st == "turnin" then c.who, c.at = fx and fx.taker, fx and fx.takerAt
      elseif st == "do" then c.obj = D.QuestObjective(x)
      else c.who, c.at = fx and fx.giver, fx and fx.giverAt end
      out[#out + 1] = c
      local at = #out
      if st ~= "turnin" and st ~= "do" and fx then openChain(x, fx, out, seen, depth + 1) end
      if st == "chain" and out[at + 1] then c.why = "after " .. out[at + 1].name end
    end
  end
  return out
end

function stateOf(q, f, seen, depth)
  local st = quickState(q)
  if st then return st end
  if not f then return "accept" end
  local req = f.req
  if req and req > myLevel() then return "later", format("from level %d", req) end
  -- the prerequisites alone (not their chains) decide "chain"; the chain list is built by the caller
  local open = false
  if #f.pre1 > 0 then
    open = true
    for _, x in ipairs(f.pre1) do if questDone(x) then open = false break end end
  end
  for _, x in ipairs(f.preG) do if not questDone(x) then open = true break end end
  if open then return "chain" end
  return "accept"
end

D.QuestState, D.OpenChain = stateOf, openChain -- a quest item's tooltip reads them (#1340)

-- The band: nil when the quest is worth taking at your level; else why it is greyed (the guide's skip, grey).
local function bandOf(st, level, gx)
  if st == "done" then return nil end
  if gx and gx.state == "skip" then return tostring(gx.why or "skipped by the plan") end
  local UI = DR.UI
  if level and UI and UI.DifficultyColor then
    local ok, hex = pcall(UI.DifficultyColor, level, myLevel())
    if ok and hex == "909090" then return "grey for you" end
  end
  return nil
end

-- Rewards: the choices learned at the quest giver or from the log (DingRushDB.qrewards, account-wide), else the
-- data plugin's (DingRushDungeons.rewards); Live:RewardPick marks the one for you, else GearQuest's quest reward.
local function store()
  if type(DingRushDB) ~= "table" then return nil end
  if type(DingRushDB.qrewards) ~= "table" then DingRushDB.qrewards = {} end
  return DingRushDB.qrewards
end
local function linkId(l) return type(l) == "string" and tonumber(l:match("item:(%d+)")) or nil end

-- Keep q's reward choices (item ids) when a list says them.
function D.LearnRewards(q, ids)
  q = tonumber(q)
  local s = store()
  if not (q and s and type(ids) == "table" and #ids > 0) then return end
  s[q] = ids
end

-- q's choices from the quest log (Mainline selects by quest id; Classic by log index), the selection put back. A
-- quest without choices is asked once a session.
local noChoices = {}
local function logChoices(q)
  local QL = C_QuestLog
  if noChoices[q] or not (GetNumQuestLogChoices and GetQuestLogItemLink and questInLog(q)) then return nil end
  local okS, prev
  if QL and QL.SetSelectedQuest then
    okS, prev = pcall(QL.GetSelectedQuest)
    pcall(QL.SetSelectedQuest, q)
  elseif SelectQuestLogEntry and GetQuestLogIndexByID then
    okS, prev = pcall(GetQuestLogSelection)
    pcall(SelectQuestLogEntry, GetQuestLogIndexByID(q))
  end
  local ids = {}
  local okN, n = pcall(GetNumQuestLogChoices, q)
  for i = 1, (okN and tonumber(n) or 0) do
    local okL, l = pcall(GetQuestLogItemLink, "choice", i)
    local id = okL and linkId(l)
    if id then ids[#ids + 1] = id end
  end
  if okS and prev then
    if QL and QL.SetSelectedQuest then pcall(QL.SetSelectedQuest, prev) else pcall(SelectQuestLogEntry, prev) end
  end
  if okN and tonumber(n) == 0 then noChoices[q] = true end
  return (#ids > 0 and #ids == tonumber(n)) and ids or nil -- an item not loaded yet: asked again on the next build
end

-- {items = {{item, name, pick}}, pick = {name, why, suits}} or nil; second result: a choice's data is still on its way
local function rewardsRaw(q, name)
  local waiting = false
  local s = store()
  local ids = s and s[q]
  if not ids then
    ids = logChoices(q)
    if ids then D.LearnRewards(q, ids) end
  end
  local d = D.Data()
  ids = ids or (d and type(d.rewards) == "table" and d.rewards[q]) or nil
  local out = { items = {} }
  for _, id in ipairs(type(ids) == "table" and ids or EMPTY) do
    out.items[#out.items + 1] = { item = id, name = D.ItemName(id) }
  end
  local L = DR.Live
  if #out.items > 0 and L and L.RewardPick then
    local ok, p = pcall(L.RewardPick, L, #out.items, function(i) return "item:" .. out.items[i].item end)
    if ok and type(p) == "table" and out.items[p.index] then
      out.items[p.index].pick = true
      out.pick = { name = out.items[p.index].name, why = p.why, suits = p.verdict ~= "value" }
    end
    -- a choice's data is on its way: built again when it comes (#845: asked ITEMS.TRIES times at most; #1167: for a pick
    -- made without it too, so its data ends the pick, D.ItemGen)
    local cached = C_Item and C_Item.IsItemDataCachedByID
    if ok and (cached or not out.pick) then
      for _, it in ipairs(out.items) do
        local okC, v = pcall(cached or tostring, it.item)
        if not (cached and okC and DR.Plain(v) == true) and D.ItemAsk(it.item) and not out.pick then waiting = true end
      end
    end
  end
  local G = DR.Gear
  if not out.pick and G and G.RewardUpgrade then
    local ok, up, item = pcall(G.RewardUpgrade, G, q, name)
    if ok and up then out.pick = { name = tostring(item), why = "a gear upgrade for you (GearQuest)", suits = true } end
  end
  if #out.items == 0 and not out.pick then return nil, waiting end
  return out, waiting
end
-- #845: inside a tile build (D.Memo) a quest's pick (every choice scored on the worn slots) is kept until the advice goes;
-- #1168: and through other items' data (D.ItemGen of its own choices: Blackrock Spire's loot loading made all ~60 picks
-- again per item, past the game's script time). A build makes PICK_MS of new picks, the next frame's build the rest.
local picks, choiceOf = {}, {} -- choiceOf[item]: a kept pick lists it (D.RewardItem)
local function itemSig(out)
  local n = 0
  for _, it in ipairs(out and out.items or EMPTY) do n = n + D.ItemGen(it.item) end
  return n
end
local later = false
local function more()
  later = false
  if D.Dirty then D.Dirty("quests") end
  local UI = DR.UI
  if UI and UI.Soon then pcall(UI.Soon, UI) end
end
local function rewardsOf(q, name)
  local sc = D.scope
  if not (sc and D.PickGen and D.ItemGen) then return (rewardsRaw(q, name)) end
  local g, p = D.PickGen(), picks[q]
  if p and p.gen == g and p.sig == itemSig(p.out) then return p.out end
  local t = debugprofilestop and debugprofilestop()
  if t and sc.pickT and t - sc.pickT >= K.PICK_MS then -- this build's share is spent: the next frame's build
    if not later and C_Timer and C_Timer.After then later = true; C_Timer.After(0, DR.Safe("dungeon quest picks", more)) end
    return p and p.out or nil
  end
  sc.pickT = sc.pickT or t
  local out, waiting = rewardsRaw(q, name)
  for _, it in ipairs(out and out.items or EMPTY) do choiceOf[it.item] = true end
  if not waiting then picks[q] = { gen = g, out = out, sig = itemSig(out) } end
  return out
end
function D.RewardItem(item) return choiceOf[tonumber(item) or 0] == true end
D.QuestRewards = rewardsOf -- #767: class mode

-- The quest giver's window shows the choices: kept for the dungeon card.
DR:On("QUEST_DETAIL", DR.Safe("dungeon rewards", function()
  if not (GetQuestID and GetNumQuestChoices and GetQuestItemLink) then return end
  local q = tonumber(GetQuestID())
  local ids, n = {}, tonumber(GetNumQuestChoices()) or 0
  for i = 1, n do
    local id = linkId(GetQuestItemLink("choice", i))
    if id then ids[#ids + 1] = id end
  end
  if q and #ids > 0 and #ids == n then D.LearnRewards(q, ids); if D.Dirty then D.Dirty() end end
end))

-- The card's model
-- The log's quests of dungeon key, objectives done or not (D.LogQuestsFor leaves the finished ones out).
local function logFor(key)
  local out, RP = {}, DR.Replan
  if not (RP and RP.QuestDungeon and DR.QuestLogInfos) then return out end
  local infos = DR.QuestLogInfos()
  for k = 1, infos.n do
    local info = infos[k]
    local q = info and not info.isHeader and DR.Plain(info.questID)
    if type(q) == "number" then
      local ok, e = pcall(RP.QuestDungeon, q)
      if ok and type(e) == "table" and e.key == key then out[#out + 1] = q end
    end
  end
  return out
end

local ORDER = { turnin = 1, ["do"] = 2, accept = 3, chain = 4, later = 5, done = 6 }
local function byState(a, b)
  if ORDER[a.state] ~= ORDER[b.state] then return ORDER[a.state] < ORDER[b.state] end
  if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
  return a.name < b.name
end

-- {list, byBoss = {[boss] = {quest}}, rest = {quest}} or nil. A quest: {q, name, level, state, why, band, obj, who, at, chain, rewards, boss};
-- band: why it is greyed (nil: in your band); who / at: the giver (or hand-in NPC) and zone; another race or class's quest is left out unless logged or done.
-- #228: the boss the data plugin's dqboss names for quest q of dungeon e, else nil
local function dataBoss(e, dd, q)
  local map = dd and type(dd.dqboss) == "table" and dd.dqboss[e.key]
  local npc = type(map) == "table" and tonumber(map[q])
  if not (npc and type(e.bosses) == "table") then return nil end
  for _, b in ipairs(e.bosses) do if tonumber(b.npc) == npc then return b end end
  return nil
end
-- #1332: a quest no database names: the client is asked for its title once; the rows are built again when it comes
local asked = {}
local function askTitle(q)
  local QL = C_QuestLog
  if asked[q] or not (QL and QL.RequestLoadQuestByID) then return end
  local t = QL.GetTitleForQuestID and QL.GetTitleForQuestID(q)
  if t and t ~= "" then return end
  asked[q] = true
  pcall(QL.RequestLoadQuestByID, q)
end
DR:On("QUEST_DATA_LOAD_RESULT", DR.Safe("dungeon quest titles", function(_, q, ok)
  if asked[tonumber(DR.Plain(q)) or 0] and DR.Plain(ok) then more() end
end))
function D.QuestCard(e, bare) -- bare: no rewards (#1167: the quests only, no pick made)
  if type(e) ~= "table" or not e.key then return nil end
  local g = D.Guide(e.key)
  local ids, seen, gq = {}, {}, {}
  local function add(q)
    q = tonumber(q)
    if q and not seen[q] then seen[q] = true; ids[#ids + 1] = q end
  end
  for _, b in ipairs(type(e.bosses) == "table" and e.bosses or EMPTY) do
    for _, q in ipairs(list(b.quests)) do add(q) end
  end
  for _, x in ipairs(g and list(g.quests) or EMPTY) do
    add(x.q)
    if tonumber(x.q) then gq[tonumber(x.q)] = x end
  end
  local dd = D.Data()
  for _, q in ipairs(list(dd and type(dd.dquests) == "table" and dd.dquests[e.key])) do add(q) end -- #219: the data plugin's
  for _, q in ipairs(D.AreaQuests(e.area) or EMPTY) do add(q) end
  for _, q in ipairs(logFor(e.key)) do add(q) end
  if #ids == 0 then return nil end
  local N = DR.Nav
  local out, names = { list = {}, byBoss = {}, rest = {} }, {}
  for _, q in ipairs(ids) do
    local f, gx = factsOf(q), gq[q]
    local st, why = stateOf(q, f, {}, 0)
    local mine = (f == nil or f.mine) or st == "done" or questInLog(q)
    if not f and gx then -- not in QuestDB: the guide's word
      local gs, gr = D.QuestStatus(q, gx, g)
      if gs == "later" then st, why = "later", gr end
    end
    if not (f or gx and gx.name) then askTitle(q) end
    local name = (f and f.name) or (gx and gx.name) or (N and N.QuestName and N.QuestName(q)) or ("quest " .. q)
    local k = norm(name)
    local prev = names[k]
    if mine and not (prev and ORDER[prev.state] <= ORDER[st]) then
      local level = (f and f.level) or (DR.UI and DR.UI.QuestLevel and DR.UI.QuestLevel(N, q)) or nil
      local it = { q = q, name = name, level = level, req = f and f.req, state = st, why = why, band = bandOf(st, level, gx) }
      if st == "turnin" then it.who, it.at = f and f.taker, f and f.takerAt
      elseif st == "do" then it.obj, it.at = D.QuestObjective(q), workAt(q)
      elseif st ~= "done" then it.who, it.at = f and f.giver, f and f.giverAt end
      if st == "chain" and f then
        it.chain = openChain(q, f, {}, { [q] = true }, 0)
        local gated -- #787: QuestTile's words: an open chain with no level gate is done before you go in
        for _, c in ipairs(it.chain) do if c.state == "later" then gated = true break end end
        if it.chain[1] then it.why = (gated and "" or "before you go in: ") .. "after " .. it.chain[1].name end
      end
      if st ~= "done" and not bare then it.rewards = rewardsOf(q, name) end
      local okR, rank = pcall(D.QuestRank, e, q)
      rank = okR and tonumber(rank) or nil
      it.boss = rank and type(e.bosses) == "table" and e.bosses[ceil(rank)] or nil
      if not it.boss then it.boss = dataBoss(e, dd, q) end -- #228: ATT's objective provider (kill / item / object)
      if prev then prev.drop = true end
      names[k] = it
      out.list[#out.list + 1] = it
    end
  end
  local kept = {}
  for _, it in ipairs(out.list) do if not it.drop then kept[#kept + 1] = it end end
  tsort(kept, byState)
  out.list = kept
  for _, it in ipairs(kept) do
    if it.boss then
      local t = out.byBoss[it.boss] or {}
      out.byBoss[it.boss] = t
      t[#t + 1] = it
    else
      out.rest[#out.rest + 1] = it
    end
  end
  if #kept == 0 then return nil end
  return out
end

-- #217: a quest row's click makes the way to the quest NOW, as /dr goto quest <id> does (#216's DR.Goto.Quest: its
-- giver with the chain before it, else its objectives or hand-in); without it, the place in chat.
function D.GotoQuest(q)
  q = tonumber(q)
  if not q then return false end
  local G = DR.Goto
  if type(G) == "table" and type(G.Quest) == "function" then
    local ok, text = G.Quest(q)
    DR.Print(ok and tostring(text) or ("goto: " .. tostring(text)))
    local N = DR.Nav
    if ok and N and N.UpdateArrow then N:UpdateArrow(true) end
    return ok
  end
  local f = factsOf(q)
  local name = (f and f.name) or ("quest " .. q)
  local st = stateOf(q, f, {}, 0)
  local who, at
  if st == "turnin" then who, at = f and f.taker, f and f.takerAt
  elseif st ~= "do" and st ~= "done" then who, at = f and f.giver, f and f.giverAt end
  if st == "done" then DR.Print(name .. ": done")
  elseif st == "do" then DR.Print(name .. ": its objectives are " .. workAt(q) .. " the dungeon")
  else
    DR.Print(format("%s: %s %s%s", name, st == "turnin" and "hand it in to" or "pick it up from", tostring(who or "its giver"),
      at and (", " .. at) or ""))
  end
  return false
end
