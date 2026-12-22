-- Dungeon, the tiles' memo (#177, #1024): D.Memo, the loot's advice made over frames (#845) and the events that end them.
local _, DR = ...
local D = DR.Dungeon
local floor = math.floor
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local now, myLevel = D._.now, D._.myLevel
-- The tiles' models are rebuilt only when what they read changed (#177: every tick was ~2,300 API calls in Gnomeregan).
-- D.Memo(slot, fn, ...) reruns fn when the state signature, the arguments (tables one level deep) or the MEMO_SEC bucket
-- (not for D.MEMO_NO_CLOCK) change; D.Dirty() bumps it from the events below. A cached result is shared: read only.
do
  local MEMO_SEC = 10
  local gen, qgen = 0, 0 -- qgen: the quest rows' own (#1024)
  local EMPTY_LOG = { n = 0 }
  D.MEMO_SEC = MEMO_SEC
  -- D.Dirty(): everything. "state": quests, kills, zones, not the advice (#845). "kill": as state, quest rows kept.
  -- "ask": only the advice is asked; the memo sees what moved by its fields (#1024). "quests": the quest rows only (#1168)
  function D.Dirty(what, why)
    if what == "ask" then
      if D.AdviceDirty then D.AdviceDirty(nil, why, true) end
      return
    end
    if what == "quests" then qgen = qgen + 1 return end
    gen = gen + 1
    if what ~= "kill" then qgen = qgen + 1 end
    if what ~= "state" and what ~= "kill" and D.AdviceDirty then D.AdviceDirty(nil, why) end
  end

  -- #1024: the quest log's content (quests, completion, objective counts) compared in place on read after a quest log
  -- event; the memo's gen moves only when it did (the game sends QUEST_LOG_UPDATE every second or two inside)
  local logSeen, logProbe, logN, logStale = {}, {}, -1, true
  local function logFill(out)
    local QL, k = C_QuestLog, 0
    local infos = DR.QuestLogInfos and DR.QuestLogInfos() or EMPTY_LOG
    local objs, done = QL and QL.GetQuestObjectives, QL and QL.IsComplete
    for i = 1, infos.n or 0 do
      local info = infos[i]
      local q = info and not info.isHeader and DR.Plain(info.questID)
      if type(q) == "number" then
        out[k + 1], out[k + 2], k = q, done and DR.Plain(done(q)) or false, k + 2
        local ok, t = false, nil
        if objs then ok, t = pcall(objs, q) end
        for _, o in ipairs(ok and type(t) == "table" and t or EMPTY_LOG) do
          if type(o) == "table" then
            out[k + 1], out[k + 2], out[k + 3] = DR.Plain(o.numFulfilled) or false, DR.Plain(o.finished) or false, DR.Plain(o.text) or false
            k = k + 3
          end
        end
        out[k + 1], k = "|", k + 1
      end
    end
    return k
  end
  local function logMoved()
    logStale = false
    local k = logFill(logProbe)
    local moved = k ~= logN
    for i = 1, k do if moved then break end moved = logProbe[i] ~= logSeen[i] end
    if moved then logSeen, logProbe, logN = logProbe, logSeen, k end
    return moved
  end

  local function count(t)
    local n = 0
    if type(t) == "table" then for _ in pairs(t) do n = n + 1 end end
    return n
  end

  -- the state signature, into out (an array) in place; returns its length
  local function state(out)
    local log = type(DingRushLog) == "table" and DingRushLog or nil
    local s = log and type(log.dungeon) == "table" and log.dungeon or nil
    local r = s and s.run
    local f = D.free
    local N = DR.Nav
    local n = log and log.nav
    local G = DR.Gear
    local gi = G and G.index
    local okH, here = pcall(D.Here, D)
    if D.bagStale then D.BagCheck() end -- #915: before gen is read
    if logStale and logMoved() then gen, qgen = gen + 1, qgen + 1 end
    if D.party == nil and D.Party then pcall(D.Party) end -- #845: made here, not by the build (that was a second build)
    out[1], out[2], out[3], out[4] = gen, DingRushDungeons, log, s
    out[5], out[6], out[7], out[8] = s and s.key, s and s.runs, s and s.inside, r
    out[9], out[10], out[11] = type(r) == "table" and r.key, type(r) == "table" and count(r.killed), f
    out[12], out[13], out[14] = type(f) == "table" and count(f.killed), D.party, N and N.steps
    out[15], out[16], out[17] = N and N.route, type(n) == "table" and n.step, myLevel()
    out[18], out[19], out[20] = okH and here or false, D.ActiveTree() or false, gi or false
    out[21], out[22] = type(gi) == "table" and gi.done, floor(now() / MEMO_SEC)
    out[23] = s and s.mode or false -- new #42
    if D.adviceChecked then D.adviceChecked = nil elseif D.AdviceCheck then D.AdviceCheck() end -- (once per GearCardNow)
    out[24] = D.AdviceGen and D.AdviceGen() or 0 -- #845
    out[25] = D.PickGen and D.PickGen() or 0 -- #1167: the reward picks' (the advice's but the party's)
    return 25
  end

  local function pack(...) return { n = select("#", ...), ... } end
  local unpack = table.unpack or unpack
  local memo = {}
  D.memo = memo
  local cur = {}

  local function sameArgs(m, ...)
    local na = select("#", ...)
    if na ~= m.args.n then return false end
    for i = 1, na do
      local a, b = select(i, ...), m.args[i]
      if type(a) == "table" and type(b) == "table" then
        for k, v in pairs(a) do if b[k] ~= v then return false end end
        for k in pairs(b) do if a[k] == nil then return false end end
      elseif a ~= b then
        return false
      end
    end
    return true
  end

  -- #1024: slots that read no clock have no MEMO_SEC bucket (D.BagCheck ends them for a bag item they read)
  local NO_CLOCK = { questChains = true, gear = true }
  D.MEMO_NO_CLOCK = NO_CLOCK
  -- #1024: the quest rows read the log, the quest data, the dungeon, the level, GearQuest's index and the reward picks
  -- (#1167: their gen, not the advice's): only these fields, field 1 their own gen (not kills, party, route or talents)
  local ONLY = { questChains = { 1, 2, 3, 4, 5, 17, 18, 20, 21, 23, 25 } }
  local ALL = {}
  for i = 1, 25 do ALL[i] = i end
  function D.Memo(slot, fn, ...)
    local k0 = state(cur)
    if NO_CLOCK[slot] then cur[22] = false end
    local only = ONLY[slot]
    if only then cur[1] = qgen end
    local m = memo[slot]
    local miss = m and m.miss or {} -- #845: what made the builds, by signature field (0: the arguments): /dr dungeon memo
    if m then
      local ok = true
      for _, i in ipairs(only or ALL) do if m.sig[i] ~= cur[i] then ok = false; miss[i] = (miss[i] or 0) + 1 break end end
      if ok and sameArgs(m, ...) then
        m.hits = m.hits + 1
        m.hitsAll = (m.hitsAll or 0) + 1
        return unpack(m.res, 1, m.res.n)
      end
      if ok then miss[0] = (miss[0] or 0) + 1 end
    end
    if logMoved() then gen, qgen = gen + 1, qgen + 1; cur[1] = only and qgen or gen end -- (a build reads the log as it is)
    local was, wasBy = D.scope, D.scopeBy
    D.scope, D.scopeBy = {}, slot -- (scopeBy: the paint, for the inline judge count)
    local got = pack(pcall(fn, ...))
    D.scope, D.scopeBy = was, wasBy
    if not got[1] then error(got[2], 0) end
    local res = { n = got.n - 1 }
    for i = 2, got.n do res[i - 1] = got[i] end
    local args = pack(...)
    for i = 1, args.n do
      local a = args[i]
      if type(a) == "table" then
        local c = {}
        for k, v in pairs(a) do c[k] = v end
        args[i] = c
      end
    end
    local sig = {}
    for i = 1, k0 do sig[i] = cur[i] end
    memo[slot] = { sig = sig, args = args, res = res, hits = 0, builds = ((m and m.builds) or 0) + 1, miss = miss,
      hitsAll = m and m.hitsAll or 0 }
    return unpack(res, 1, res.n)
  end
  D.MEMO_FIELDS = { "dirty", "data", "log", "mode", "mode key", "runs", "inside", "run", "run key", "kills", "free run",
    "free kills", "party", "steps", "route", "step", "level", "here", "talents", "gear index", "gear index done", "10 s", "mode kind", "item advice", "reward picks" }
  function D.MemoLines()
    local out = {}
    for slot, m in pairs(memo) do
      local why = {}
      for i, n in pairs(m.miss or {}) do why[#why + 1] = format("%s %d", i == 0 and "arguments" or tostring(D.MEMO_FIELDS[i] or i), n) end
      table.sort(why)
      out[#out + 1] = format("%s: %d builds, %d hits; rebuilt for: %s", tostring(slot), m.builds or 0, m.hitsAll or 0,
        #why > 0 and table.concat(why, ", ") or "-")
    end
    table.sort(out)
    return out
  end

  -- #845: the loot's advice made over frames, SLICE_MS a frame, never inside one paint. D.AdviceWarm() -> true while
  -- items are left (the card is then built from what is kept and painted again when all is in); nil where no frame clock is.
  local warm = {}
  D.warm = warm
  -- #1024: an item's advice made again says what it said (its gen aside)
  local function sameAdvice(a, b)
    local same = DR.UI and DR.UI._ and DR.UI._.sameRows
    if not (same and type(a) == "table" and type(b) == "table") then return false end
    return a.roll == b.roll and a.why == b.why and same(a.up, b.up, 1) and same(a.et, b.et, 1)
  end
  -- the slots built from the kept advice of gen g (their last argument the warm's true) are the cards made now
  local LAZY = { "gear", "hud", "boss" }
  local function unlazy(g)
    for _, slot in ipairs(LAZY) do
      local m = memo[slot]
      local n = m and m.args.n or 0
      if n > 0 and m.args[n] == true and m.sig[24] == g then m.args[n] = nil end
    end
  end
  -- #1024: the loop runs in a coroutine; D.pause (the gear model's, between its goals) ends a slice inside one judge
  local co_create, co_resume, co_status, co_yield, co_running =
    coroutine.create, coroutine.resume, coroutine.status, coroutine.yield, coroutine.running
  local sliceT0, sliceMs = 0, 6
  local function pause()
    local t = debugprofilestop()
    warm.goals, warm.gap = (warm.goals or 0) + 1, math.max(warm.gap or 0, t - (warm.at or t)) -- (tests: what one slice holds)
    warm.at = t
    if t - sliceT0 >= sliceMs and co_running() then co_yield(); warm.at = debugprofilestop() end
  end
  local function warmLoop(w)
    local R = DR.GearRank
    local pc = R and R.PcallY or pcall -- (a plain pcall stops the model's yield)
    while w.i <= #w.list do
      local item = w.list[w.i]
      local old = D.advice[item]
      local ok, err = pc(D.Advised, item)
      if not ok then DR:Error("dungeon advice", err) end
      if not w.moved and not sameAdvice(old, D.advice[item]) then w.moved = true end
      w.i = w.i + 1
      if not ok or (w.i <= #w.list and debugprofilestop() - sliceT0 >= sliceMs) then co_yield() end
    end
  end
  local function warmStep()
    warm.timer = nil
    local w, clock = warm.job, debugprofilestop
    if not (w and clock) then return end
    if w.gen ~= D.AdviceGen() then warm.job = nil return end -- (the next paint starts it again; a judge half made keeps nothing)
    sliceT0, sliceMs = clock(), tonumber(D.ADVICE.SLICE_MS) or 6
    w.co = w.co or co_create(warmLoop)
    local was, wasBy, wasP = D.scope, D.scopeBy, D.pause
    D.scope, D.scopeBy, D.pause, warm.goals, warm.at = {}, nil, pause, 0, sliceT0
    local ok, err = co_resume(w.co, w)
    D.scope, D.scopeBy, D.pause = was, wasBy, wasP
    warm.maxGoals = math.max(warm.maxGoals or 0, warm.goals) -- (tests: the model's goals in one slice)
    if not ok then DR:Error("dungeon advice", err); w.i = #w.list + 1 end
    if co_status(w.co) == "dead" then
      w.done = true
      if not w.moved then unlazy(w.gen) -- #1024: nothing said otherwise: what was painted stays
      else D.MarkTile() end
    else
      warm.timer = true
      C_Timer.After(0, DR.Safe("dungeon advice", warmStep))
    end
  end
  function D.AdviceWarm()
    if D.bagStale then D.BagCheck() end -- #915: first, so a new piece of gear is advised in slices too
    D.AdviceCheck()
    D.adviceChecked = true
    local ms = tonumber(D.ADVICE.SLICE_MS) or 0
    if not (debugprofilestop and C_Timer and C_Timer.After) or ms <= 0 then return nil end
    local e = D:Active() or D:Here()
    if not (e and type(e.bosses) == "table") then return nil end
    local w, g = warm.job, D.AdviceGen()
    if not (w and w.gen == g and w.key == e.key) then
      local list, seen = {}, {}
      for _, b in ipairs(e.bosses) do
        for _, l in ipairs(D.AllLoot(b)) do -- #890: own loot and world drops
          local item = tonumber(l[1])
          local a = item and not seen[item] and D.advice[item]
          if item and not seen[item] and not (a and a.gen == g) then list[#list + 1] = item end
          if item then seen[item] = true end
        end
      end
      w = { gen = g, key = e.key, list = list, i = 1, done = #list == 0 }
      warm.job = w
    end
    if w.done then return nil end
    if not warm.timer then
      warm.timer = true
      C_Timer.After(0, DR.Safe("dungeon advice", warmStep))
    end
    return true
  end

  -- #1024: the tile paints again (one mark, one move of the window's signature: UI.DungeonMark)
  function D.MarkTile()
    local UI = DR.UI
    if UI and UI.DungeonMark then UI.DungeonMark() elseif UI then UI.dungeonDirty = true end
  end
  function D.GearCardNow() return D.Memo("gear", D.GearCard, D.AdviceWarm()) end
  function D.QuestRowsNow(key, ordOf) return D.Memo("quests", D.QuestRows, key, type(ordOf) == "table" and ordOf or {}) end

  for _, ev in ipairs({ "PLAYER_EQUIPMENT_CHANGED" }) do
    DR:On(ev, function() D.Dirty() end)
  end
  -- #1024: the client sends these with nothing changed too (the talents, the tree and the level are compared)
  for _, ev in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_TALENT_UPDATE", "CHARACTER_POINTS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED" }) do
    DR:On(ev, function() D.Dirty("ask", "event: " .. ev) end)
  end
  -- #845: these change the tiles' rows, never an item's advice
  for _, ev in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do
    DR:On(ev, function() logStale = true; D.Dirty("state") end)
  end
  for _, ev in ipairs({ "ENCOUNTER_END", "BOSS_KILL" }) do DR:On(ev, function() logStale = true; D.Dirty("kill") end) end
  -- #1024: these come with nothing changed too: the log is compared when a tile reads it
  for _, ev in ipairs({ "QUEST_LOG_UPDATE", "UNIT_QUEST_LOG_CHANGED" }) do DR:On(ev, function() logStale = true end) end
  -- #845: the roster event comes every few seconds in a dungeon: the advice goes only when the party itself changed
  function D.PartySig()
    local t = {}
    local okP, party = pcall(D.Party)
    for i, p in ipairs(okP and type(party) == "table" and party or {}) do
      t[i] = tostring(p.name) .. ":" .. tostring(p.class) .. ":" .. tostring(p.level) .. ":" .. tostring(p.role)
    end
    for _, m in ipairs(D.RaidMembers()) do t[#t + 1] = tostring(m.name) .. ":" .. tostring(m.class) end -- #1040
    return table.concat(t, ",")
  end
  local function roster()
    local sig = D.PartySig()
    local same = sig == D.partySig
    D.partySig = sig
    if not same then D.Dirty(nil, "party") end -- #1024: the same party changes nothing (D.Party keeps its table)
  end
  for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED", "ROLE_CHANGED_INFORM" }) do DR:On(ev, roster) end
  -- (#915: bag updates end the tiles through D.BagCheck, Core.lua, only when something they read came or went)
  -- item data arriving: only for an item the tiles asked for (D.ItemAsk), never for another addon's (#845)
  -- #1168: the quest rows only for a reward choice's (Blackrock Spire's loot loading rebuilt them once per item)
  local function itemData(_, item)
    if not D.ItemAnswer(item) then return end
    D.AdviceDirty(item, "item loaded")
    D.Dirty(D.RewardItem and D.RewardItem(item) and "state" or "kill")
  end
  DR:On("GET_ITEM_INFO_RECEIVED", itemData)
  DR:On("ITEM_DATA_LOAD_RESULT", itemData)
end
