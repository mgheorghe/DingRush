-- Dungeon, part 2/5 (#153): the list and the pick, the quests tile's rows, the mode and the prep overlay.
local _, DR = ...
local D = DR.Dungeon
local max = math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tinsert, tconcat, tsort = table.insert, table.concat, table.sort
-- #153: the earlier parts' locals (D._)
local DOT, now, num, myLevel, fmtK, norm = D._.DOT, D._.now, D._.num, D._.myLevel, D._.fmtK, D._.norm
local slotLabel = D._.slotLabel
---------------------------------------------------------------------------
-- The list and the pick
---------------------------------------------------------------------------
local function questDone(q)
  local N = DR.Nav
  if N and N.TurnedIn then return N.TurnedIn(q) end
  return C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted and C_QuestLog.IsQuestFlaggedCompleted(q) or false
end
local function questInLog(q)
  local N = DR.Nav
  if N and N.InLog then return N.InLog(q) end
  return C_QuestLog and C_QuestLog.IsOnQuest and C_QuestLog.IsOnQuest(q) or false
end

-- #175: the quests tile. A quest's state comes live from the quest log; the guide's state only for a quest
-- not in the log (where it starts, what it waits on).
do
  local SHOWN = { log = true, ready = true, chain = true, inside = true, after = true, post = true, prep = true }
  local RANK = { turnin = 1, ["do"] = 2, accept = 3, later = 4, done = 5 }
  local MERGE = { turnin = 1, ["do"] = 2, accept = 3, done = 4, later = 5 } -- merge order: a variant turned in covers the rest
  local MAX_ROWS = 8
  D.QUEST_ROWS = MAX_ROWS

  -- "done" | "turnin" | "do" | "accept" | "later", and the reason for "later" ("after Gnogaine", "at level 28").
  -- guide (optional): lets an "after" quest whose quest before it is turned in be taken.
  function D.QuestStatus(q, gq, guide)
    q = tonumber(q)
    if not q then return "later", "unknown quest" end
    if questDone(q) then return "done" end
    local N = DR.Nav
    if questInLog(q) then
      if N and N.ObjectivesDone and N.ObjectivesDone(q) then return "turnin" end
      return "do"
    end
    gq = type(gq) == "table" and gq or nil
    local req = gq and tonumber(gq.req)
    if req and req > myLevel() then return "later", format("at level %d", req) end
    local st = gq and gq.state
    if st == "post" then -- #789: the run opens it (Somber News, Shaw Needs To Know): to take once its chain is done
      local okP, open = pcall(function() return N and N.OpenPrereqs and N.OpenPrereqs(q) or {} end)
      if okP and type(open) == "table" and #open == 0 then return "accept" end
      return "later", "after the run"
    end
    if st == "after" then
      local why = tostring(gq.why or "")
      local pre = why:match("^after (.-), ") or why:match("^after (.+)$")
      if pre and type(guide) == "table" then
        for _, o in ipairs(type(guide.quests) == "table" and guide.quests or {}) do
          if o.name == pre and tonumber(o.q) ~= q and questDone(tonumber(o.q)) then return "accept" end
        end
      end
      return "later", pre and ("after " .. pre) or (why ~= "" and why or "a later run")
    end
    if st == "skip" then
      -- new #42: dungeon mode put it in its block (its giver is a block step): to accept
      local ms = D:State()
      if ms and guide and D.Guide(ms.key) == guide and D:BlockQuests(ms)[q] then return "accept" end
      return "later", tostring(gq.why or "skipped")
    end
    return "accept"
  end

  local function place(s)
    if type(s) ~= "table" or not (s.map and s.x and s.y) then return nil end
    local UI = DR.UI
    if UI and UI.PlaceName then
      local ok, t = pcall(UI.PlaceName, DR.Nav, s.map, s.x, s.y, s)
      if ok and type(t) == "string" and t ~= "" then return t end
    end
    local ok, info = pcall(function() return C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(s.map) end)
    return ok and type(info) == "table" and DR.Plain(info.name) or nil
  end

  local function npcName(id)
    local db = _G.NpcDB
    if not (id and type(db) == "table" and type(db.Get) == "function") then return nil end
    local ok, v = pcall(db.Get, id, "name")
    return ok and type(v) == "string" and v or nil
  end

  -- The first objective still open, as the quest log words it ("0/1 Prismatic Punch Card").
  function D.QuestObjective(q)
    local f = C_QuestLog and C_QuestLog.GetQuestObjectives
    if not (f and q) then return nil end
    local ok, t = pcall(f, q)
    t = ok and DR.Plain(t) or nil
    if type(t) ~= "table" then return nil end
    for _, o in ipairs(t) do
      if type(o) == "table" and not DR.Plain(o.finished) then
        local txt = DR.Plain(o.text)
        if type(txt) == "string" and txt ~= "" then return txt end
        local a, b = num(o.numFulfilled), num(o.numRequired)
        if a and b then return format("%d/%d", a, b) end
      end
    end
    return nil
  end

  -- the rows' order: by route place, then the rest by status and the guide's order
  local function byPlace(a, b)
    if a.ord and b.ord then if a.ord ~= b.ord then return a.ord < b.ord end return a.gi < b.gi end
    if a.ord or b.ord then return a.ord ~= nil end
    if RANK[a.status] ~= RANK[b.status] then return RANK[a.status] < RANK[b.status] end
    return a.gi < b.gi
  end

  -- rows = {{q, qs, name, status, ord, where, obj, xp, why, tip}} in display order (at most 8), summary = {turnin, todo, accept, later, done,
  -- left = {rows not shown}, skipped = {{q, name, why}}, text}. ordOf[q]: the route place of q's next step (the row's badge). stepAt[place]
  -- (#38): the route step at each place after NOW; given it, the NOW quest has no row, and a place with no quest row gets {step, ord, status = "step"}.
  function D.QuestRows(key, ordOf, stepAt)
    ordOf = type(ordOf) == "table" and ordOf or {}
    local N = DR.Nav
    local g = D.Guide(key)
    local e = D.Entry(key)
    local dname = e and e.name or tostring(key)
    local cand, order = {}, {}
    local function add(q)
      q = tonumber(q)
      if not q then return nil end
      local c = cand[q]
      if not c then c = { q = q }; cand[q] = c; order[#order + 1] = q end
      return c
    end
    -- the dungeon-mode block in the step view
    for _, s in ipairs(N and type(N.steps) == "table" and N.steps or {}) do
      if s.dprep == key then
        if s.q and (s.type == "ACCEPT" or s.type == "COMPLETE" or s.type == "TURNIN") then
          local c = add(s.q)
          c[s.type] = c[s.type] or s
          c.name = c.name or s.name
          c.xp = c.xp or tonumber(s.xp)
        elseif s.type == "DUNGEON" then
          for _, q in ipairs(type(s.quests) == "table" and s.quests or {}) do add(q) end
        end
      end
    end
    -- the guide's quests (a skipped one only when it is in your log)
    local gq, skipped = {}, {}
    for _, x in ipairs(g and type(g.quests) == "table" and g.quests or {}) do
      local q = tonumber(x.q)
      if q then
        gq[q] = x
        if x.state == "skip" then
          if questInLog(q) or cand[q] then add(q) else skipped[#skipped + 1] = { q = q, name = x.name, why = x.why } end
        elseif SHOWN[x.state] then
          add(q)
        end
      end
    end
    -- the quests in your log done inside that the guide doesn't list (#171)
    local okL, extra = pcall(D.LogQuestsFor, key)
    for _, q in ipairs(okL and type(extra) == "table" and extra or {}) do add(q) end
    -- the guide's steps say where a quest starts and ends when the view has no step for it
    for _, s in ipairs(g and type(g.steps) == "table" and g.steps or {}) do
      local c = s.q and cand[tonumber(s.q)]
      if c and (s.type == "ACCEPT" or s.type == "TURNIN") then
        c[s.type] = c[s.type] or s
        c.xp = c.xp or tonumber(s.xp)
      end
    end
    -- one row per name (the Sparklematic 5200! variants), 0 XP quests not in your log left out
    local groups, gorder = {}, {}
    for idx, q in ipairs(order) do
      local c, x = cand[q], gq[q]
      local inLog = questInLog(q)
      local xp = x and tonumber(x.xp) or c.xp
      if inLog or xp ~= 0 or (c.ACCEPT and c.ACCEPT.all) or (c.TURNIN and c.TURNIN.all) then -- new #42: the block's own
        local name = (x and x.name) or c.name or (N and N.QuestName and N.QuestName(q)) or ("quest " .. q)
        local status, reason = D.QuestStatus(q, x, g)
        local it = { q = q, c = c, x = x, name = name, status = status, reason = reason, xp = xp, idx = idx, inLog = inLog }
        local k = norm(name)
        local grp = groups[k]
        if not grp then grp = {}; groups[k] = grp; gorder[#gorder + 1] = k end
        grp[#grp + 1] = it
      end
    end
    local all = {}
    for gi, k in ipairs(gorder) do
      local grp = groups[k]
      local best, qs, ord = grp[1], {}, nil
      for _, it in ipairs(grp) do
        qs[#qs + 1] = it.q
        if MERGE[it.status] < MERGE[best.status] then best = it end
        local o = tonumber(ordOf[it.q])
        if o and (not ord or o < ord) then ord = o end
      end
      if best.status == "done" then ord = nil end
      local c, x, st = best.c, best.x, best.status
      local row = { q = best.q, qs = qs, name = best.name, status = st, ord = ord, xp = best.xp, gi = gi,
        why = x and x.why or best.reason, reason = best.reason }
      local tip = {}
      local lv
      if DR.UI and DR.UI.QuestLevel then
        local ok, v = pcall(DR.UI.QuestLevel, N, best.q)
        lv = ok and tonumber(v) or nil
      end
      tip[1] = { title = lv and format("[%d] %s", lv, best.name) or best.name }
      if st == "turnin" then
        row.where = place(c.TURNIN)
        local npc = c.TURNIN and npcName(c.TURNIN.npc)
        if npc and row.where then tip[#tip + 1] = format("Turn in to %s, %s", npc, row.where)
        elseif row.where then tip[#tip + 1] = "Turn in at " .. row.where
        else tip[#tip + 1] = "Ready to turn in" end
      elseif st == "do" then
        row.where = "inside"
        row.obj = D.QuestObjective(best.q)
        tip[#tip + 1] = row.obj and format("Objectives left: %s, inside %s", row.obj, dname) or ("Done inside " .. dname)
      elseif st == "accept" then
        local inside = x and x.state == "inside"
        row.where = (not inside and place(c.ACCEPT)) or "inside"
        local npc = not inside and c.ACCEPT and npcName(c.ACCEPT.npc)
        if row.where == "inside" then tip[#tip + 1] = "Picked up inside " .. dname
        elseif npc then tip[#tip + 1] = format("Pick it up from %s, %s", npc, row.where)
        else tip[#tip + 1] = "Pick it up at " .. row.where end
      elseif st == "later" then
        row.where = best.reason
        tip[#tip + 1] = "Later: " .. tostring(best.reason or "a later run")
      else
        tip[#tip + 1] = "Turned in"
      end
      local G = DR.Goto -- #747: an objective that needs a summon item you don't have
      local need = (st == "do" or st == "accept") and G and G.Need and G.Need(best.q)
      if need and not need.have then
        row.where, row.need = "needs the " .. need.name, need.name
        for _, l in ipairs(G.NeedLines(need)) do tip[#tip + 1] = l end
      end
      if (tonumber(row.xp) or 0) > 0 then tip[#tip + 1] = fmtK(row.xp) .. " XP" end
      if x and x.why and x.why ~= best.reason then tip[#tip + 1] = tostring(x.why) end
      row.tip = tip
      all[#all + 1] = row
    end
    tsort(all, byPlace)
    local sum = { turnin = 0, todo = 0, accept = 0, later = 0, done = 0, left = {}, skipped = skipped }
    for _, r in ipairs(all) do
      local k = r.status == "do" and "todo" or r.status
      sum[k] = sum[k] + 1
    end
    if type(stepAt) == "table" then
      local kept, taken, last = {}, {}, 0
      for _, r in ipairs(all) do
        if r.ord ~= 1 then
          kept[#kept + 1] = r
          if r.ord then taken[r.ord] = true; if r.ord > last then last = r.ord end end
        end
      end
      for p = 2, last - 1 do
        if not taken[p] and type(stepAt[p]) == "table" then
          kept[#kept + 1] = { step = stepAt[p], ord = p, status = "step", gi = 0 }
        end
      end
      tsort(kept, byPlace)
      all = kept
    end
    -- more than 8: done rows go first, then later ones, then from the end
    local drop = {}
    local over = #all - MAX_ROWS
    for _, want in ipairs({ "done", "later", false }) do
      for i = #all, 1, -1 do
        if over <= 0 then break end
        local r = all[i]
        if not drop[r] and (want == false or r.status == want) then drop[r] = true; over = over - 1 end
      end
    end
    local rows = {}
    for _, r in ipairs(all) do
      if drop[r] then sum.left[#sum.left + 1] = r else rows[#rows + 1] = r end
    end
    local parts = {}
    if sum.turnin > 0 then parts[#parts + 1] = format("%d to turn in", sum.turnin) end
    if sum.todo > 0 then parts[#parts + 1] = format("%d to do", sum.todo) end
    if sum.accept > 0 then parts[#parts + 1] = format("%d to accept", sum.accept) end
    if #parts > 0 then sum.text = tconcat(parts, DOT)
    elseif sum.later > 0 then sum.text = format("%d for a later run", sum.later)
    else sum.text = "all quests done" end
    return rows, sum
  end
end

-- #614: an upgrade card's worth in XP from the gear model (Model.GearXP: the kill cycle with and without it, over the levels it is
-- worn). The model's card gain is the levelling goal's relative gain: kills an hour x (1 + gain), the cycle / (1 + gain). nil: the
-- card is not the model's (a stat-score gain), the guide's own XP per gain stands.
function D.GearGxp(up, level)
  if not (type(up) == "table" and up.src == "model" and (tonumber(up.gain) or 0) > 0 and DR.Model and DR.Model.GearXP) then return nil end
  return DR.Model.GearXP(1 + up.gain, 1, level or (UnitLevel and UnitLevel("player")) or 1)
end

-- Upgrades still open from a guide's keys: [{item, slot, p, gxp, name, gain}] (owned or beaten: gone).
function D.OpenKeys(g)
  local out = {}
  for _, k in ipairs(type(g) == "table" and type(g.keys) == "table" and g.keys or {}) do
    local up = D.Upgrade(k.item)
    if up then
      out[#out + 1] = { item = k.item, slot = up.slot, p = tonumber(k.p) or 0, gain = up.gain, boss = k.boss,
        gxp = D.GearGxp(up) or (tonumber(k.gxp) or 0) * (up.gain / max(0.01, tonumber(k.gain) or up.gain)),
        name = k.name or D.ItemName(k.item) }
    end
  end
  tsort(out, function(a, b) return a.gxp * a.p > b.gxp * b.p end)
  return out
end

-- Quest XP still to collect from a guide (in the log or collectable, not turned in).
-- #409: counted false is an earlier wing of a multi-wing quest (XP belongs to the last wing).
function D.OpenQuests(g)
  local xp, n, inLog = 0, 0, 0
  for _, e in ipairs(type(g) == "table" and type(g.quests) == "table" and g.quests or {}) do
    local st = e.state
    if (st == "log" or st == "ready" or st == "chain") and e.q and not questDone(e.q) and e.counted ~= false then
      xp, n = xp + (tonumber(e.xp) or 0), n + 1
      if questInLog(e.q) then inLog = inLog + 1 end
    end
  end
  return xp, n, inLog
end

-- #614: the reward items of g's open quests (the ones OpenQuests counts) that are upgrades for you -> {gxp, item, q}, the best
-- choice of each quest. gxp: D.GearGxp (the gear model's kill cycle); a card that is not the model's: the guide's own XP per gain
-- (its keys' gxp / gain; no keys: no price).
function D.RewardUpgrades(g)
  local per = 0
  for _, k in ipairs(type(g) == "table" and type(g.keys) == "table" and g.keys or {}) do
    local gn = tonumber(k.gain) or 0
    if gn > 0 then per = max(per, (tonumber(k.gxp) or 0) / gn) end
  end
  local out = {}
  if type(g) ~= "table" then return out end
  local dd = D.Data()
  local store = type(DingRushDB) == "table" and type(DingRushDB.qrewards) == "table" and DingRushDB.qrewards or {}
  for _, e in ipairs(type(g.quests) == "table" and g.quests or {}) do
    local st = e.state
    if (st == "log" or st == "ready" or st == "chain") and e.q and not questDone(e.q) and e.counted ~= false then
      local ids = store[e.q] or (dd and type(dd.rewards) == "table" and dd.rewards[e.q]) or nil
      local best
      for _, id in ipairs(type(ids) == "table" and ids or {}) do
        local up = D.Upgrade(id)
        if up and (tonumber(up.gain) or 0) > 0 and (not best or up.gain > best.gain) then best = { gain = up.gain, item = id, up = up } end
      end
      local gx = best and (D.GearGxp(best.up) or best.gain * per)
      if gx and gx > 0 then out[#out + 1] = { gxp = gx, item = best.item, q = e.q } end
    end
  end
  return out
end

-- #120: the group wait by role (Role.lua): minutes, the role that gets it, the channel, why. Without Role.lua,
-- the planner's flat chars[you].wait.
function D.Wait()
  local R = DR.RoleWait
  if R and R.Wait then
    local t = now()
    if D.waitV and D.waitT and t - D.waitT < 2 then return D.waitV[1], D.waitV[2], D.waitV[3], D.waitV[4] end
    local ok, w, role, ch, why = pcall(R.Wait, R)
    if ok and tonumber(w) then
      D.waitV, D.waitT = { w, role, ch, why }, t
      return w, role, ch, why
    end
    if not ok then DR:Error("dungeon wait", w) end
  end
  local c = D.Char()
  return tonumber(c and c.wait) or 10, c and c.role or "dps", "plan", "plan"
end

-- #287 (#252 S7, Plan.K.dungeonListSec): the seconds an XP is worth (Plan.XPSec's bid) the list, its tip, on-way
-- turn-ins and the prep's order price by; nil with the switch off (their XP-an-hour rules).
function D.SecBid(level)
  local P = DR.Plan
  if not (P and P.K and P.K.dungeonListSec and P.XPSec) then return nil end
  local bid = tonumber((P.XPSec(level or myLevel())))
  return bid and bid > 0 and bid or nil
end

-- #120: a guide re-priced at your wait now (g.wait, else chars[you].wait): the cost of one more run and of the first, the runs that pay,
-- their XP/h, the wait. #287 (D.SecBid): costs are the run's own seconds (wait, clear, prep); a run pays when its XP x the bid beats
-- them; cost and costFirst are those seconds in XP at the bid.
function D.Live(g, e)
  if type(g) ~= "table" then return nil end
  local c = D.Char()
  local w = D.Wait()
  local w0 = tonumber(g.wait) or tonumber(c and c.wait) or w
  local lam = (tonumber(c and c.xph) or 0) / 3600
  local delta = (w - w0) * 60 * lam
  local more = max(0, (tonumber(g.cost) or 0) + delta)
  local first = max(0, (tonumber(g.costFirst) or tonumber(g.cost) or 0) + delta)
  local runs, xph = tonumber(g.runs) or 0, tonumber(g.xph) or 0
  local vals = type(g.value) == "table" and g.value or nil
  local clear, prep = tonumber(g.clear) or tonumber(e and e.clear), tonumber(g.prep)
  local bid = clear and D.SecBid()
  if bid then
    local sec = (clear + w) * 60
    more, first = sec / bid, (sec + (prep or 0) * 60) / bid
  end
  if vals and #vals > 0 then
    runs = 0
    for k, v in ipairs(vals) do
      if (tonumber(v) or 0) < (k == 1 and first or more) then break end
      runs = k
    end
    if clear and prep then
      local n, total = max(1, runs), 0
      for k = 1, n do total = total + (tonumber(vals[k]) or 0) end
      xph = total / max(1e-6, (prep + n * (clear + w)) / 60)
    end
  end
  return { cost = more, costFirst = first, runs = runs, xph = xph, wait = w, bid = bid or nil }
end

-- #294: Forever's yellow LFG band is lo..hi. Scarlet Monastery: keep grey earlier wings when a higher wing is yellow.
local function smKey(key)
  return type(key) == "string" and key:sub(1, 16) == "ScarletMonastery"
end

function D:List(level)
  local d = D.Data()
  if not d then return {} end
  level = level or myLevel()
  local gf = D.FinderLevels()
  local out, yellow, row = {}, {}, {}
  for _, e in ipairs(d.list) do
    local lo, hi = tonumber(e.lo), tonumber(e.hi)
    local f = gf and gf[e.key]
    if f and f.lo then lo, hi = f.lo, f.hi or hi end
    row[e.key] = { e = e, lo = lo, hi = hi, f = f }
    if lo and level >= lo - 1 and level <= (hi or 60) then yellow[e.key] = true end
  end
  local smYellow = false
  for k in pairs(yellow) do if smKey(k) then smYellow = true break end end
  for _, e in ipairs(d.list) do
    local r = row[e.key]
    if yellow[e.key] or (smYellow and smKey(e.key)) then
      local g = D.Guide(e.key)
      local qxp, nq, inLog = D.OpenQuests(g)
      local keys = D.OpenKeys(g)
      local live = D.Live(g, e) -- #120: at the wait your role has now
      local f = r.f
      out[#out + 1] = { e = e, g = g, lo = r.lo, hi = r.hi, xp = qxp, quests = nq, inLog = inLog, keys = keys,
        name = (f and f.name) or e.name, xph = live and live.xph or 0, runs = live and live.runs or 0,
        wait = live and live.wait or nil }
    end
  end
  return out
end

-- #119: how much a dungeon's XP/h counts by your settings: 1 in the plan or while inside; one you left out
-- counts Dungeon.K.PREF_PARTY in a party (you grouped anyway), 0 solo.
function D.PrefFactor(e)
  if not (DR.DungeonWanted and e) then return 1 end
  if DR.DungeonWanted(e.key) then return 1 end
  local sit = DR.Situation and DR.Situation() or {}
  local here = D:Here()
  if here and here.key == e.key then return 1 end
  return sit.party and DR.Dungeon.K.PREF_PARTY or 0
end

-- The recommended one: the best XP/h (as your settings price it) whose window holds your level and that still pays.
-- #287 (D.SecBid): instead the most seconds to 60 a run saves (Plan.DungeonSaves, as the plan's offer prices it),
-- over 0; r.saves and r.sec (the run's seconds) are set on the rows priced. XP/h stays the list's readout.
function D:Pick(list)
  local best, bestV
  local P = D.SecBid() and DR.Plan
  local level = myLevel()
  for _, r in ipairs(list or self:List()) do
    if r.g and (r.runs > 0) and (r.quests > 0 or #r.keys > 0) and level >= (r.lo or 0) - 1 then
      local v
      if P and P.DungeonSaves then
        r.saves, r.sec = P.DungeonSaves(r.e, level)
        v = r.saves and r.saves * D.PrefFactor(r.e) or 0
      else
        v = r.xph * D.PrefFactor(r.e)
      end
      if v > 0 and (not bestV or v > bestV) then best, bestV = r, v end
    end
  end
  return best
end

-- #294: the entrance and what a dungeon needs first, from the world copy's facts (DungeonData, the data plugin)
local ES_WORDS = { play = "recorded in play", agree = "two sources agree", single = "one source, ESTIMATE",
  pin = "the map pin, ESTIMATE" }
local REACH_WORDS = { swim = "a swim", capital = "inside the capital" }
local function mySide()
  local f = UnitFactionGroup and UnitFactionGroup("player")
  return f == "Horde" and "H" or "A"
end
D.ES_WORDS = ES_WORDS

-- "Entrance: Alterac Mountains 8.9, 59.6 (recorded in play); outer door 24.3, 39.8; a swim; across Horde land", or nil
function D.EntranceText(e, side)
  if type(e) ~= "table" or not (e.map and e.x and e.y) then return nil end
  local zone = DR.ZoneName and DR.ZoneName(e.map) or tostring(e.map)
  local out = format("Entrance: %s %.1f, %.1f (%s)", tostring(zone), tonumber(e.x) or 0, tonumber(e.y) or 0,
    ES_WORDS[e.es or "pin"] or tostring(e.es))
  local door = type(e.door) == "table" and e.door or nil
  if door and door[2] and door[3] then out = out .. format("; outer door %.1f, %.1f", door[2], door[3]) end
  if REACH_WORDS[e.reach] then out = out .. "; " .. REACH_WORDS[e.reach] end
  side = side or mySide()
  if e.free and e.free ~= "AH" and e.free ~= side then
    out = out .. "; across " .. (e.free == "H" and "Horde" or "Alliance") .. " land"
  end
  return out
end

-- The quests your side still needs before a dungeon lets you in (its key's chain): {q...} not turned in nor in your
-- log, in order; {} when none or all are done.
function D.NeedsOpen(e, side)
  local qs = type(e) == "table" and e["nq" .. (side or mySide())] or nil
  local out = {}
  for _, q in ipairs(type(qs) == "table" and qs or {}) do
    if not questDone(q) and not questInLog(q) then out[#out + 1] = q end
  end
  return out
end

-- "Needs the Dalaran Sewer Key: 2 quests, from Hillsbrad Foothills" while some are open; the world's words otherwise
-- ("the Scarlet Key opens the Armory and the Library"); nil when the dungeon needs nothing.
function D.NeedsText(e, side)
  if type(e) ~= "table" or type(e.needs) ~= "string" then return nil end
  side = side or mySide()
  local what = e.needs:match("^([^:]+):") or e.needs
  local open = D.NeedsOpen(e, side)
  if #open == 0 then
    if type(e["nq" .. side]) == "table" then return nil end
    return "Needs " .. what
  end
  local z = e["nz" .. side]
  local where = z and DR.ZoneName and DR.ZoneName(z)
  return format("Needs the %s: %d quest%s%s", (what:gsub("^[Tt]he ", "")), #open, #open == 1 and "" or "s",
    where and (", from " .. tostring(where)) or "")
end

local function listLine(r)
  local parts = { format("%s %s-%s", r.name, tostring(r.lo or "?"), tostring(r.hi or "?")) }
  if r.quests > 0 then
    parts[#parts + 1] = format("%d quest%s for you (%s XP)%s", r.quests, r.quests == 1 and "" or "s", fmtK(r.xp),
      r.inLog > 0 and format(", %d in your log", r.inLog) or "")
  else
    parts[#parts + 1] = "no quests for you"
  end
  if #r.keys > 0 then
    parts[#parts + 1] = format("%d upgrade%s (best: %s)", #r.keys, #r.keys == 1 and "" or "s", slotLabel(r.keys[1].slot))
  end
  local needs = D.NeedsText(r.e)
  if needs then parts[#parts + 1] = needs end
  if not r.g then parts[#parts + 1] = "no guide yet (re-run the planner)" end
  if DR.DungeonWanted and r.e and not DR.DungeonWanted(r.e.key) then parts[#parts + 1] = "off in your settings" end
  return tconcat(parts, DOT)
end

---------------------------------------------------------------------------
-- Mode and the prep overlay
---------------------------------------------------------------------------
function D:State()
  local log = DingRushLog
  if type(log) ~= "table" then return nil end
  local s = log.dungeon
  return type(s) == "table" and s.key and s or nil
end

function D:Active() local s = self:State(); return s and D.Entry(s.key) or nil, s end

local function copyStep(s, key)
  local a = {}
  for k, v in pairs(s) do a[k] = v end
  a.dprep = key
  return a
end

-- The prep steps in the best order from where you stand: the guide's, nearest first (#89 Greedy) or the local
-- search, by the re-planner's Score (XP - lambda x seconds). #165: legs use the travel network, and the way on
-- to the entrance counts (ctx.to), so a pickup on the way goes last. #287 (D.SecBid): lambda = 1 / the bid.
function D.OrderPrep(defs)
  local RP = DR.Replan
  if not (RP and RP.Score and RP.Greedy and RP.LocalSearch and RP.Valid) then return defs, "guide" end
  local QSTEP = { ACCEPT = 1, COMPLETE = 2, TURNIN = 3 }
  local items, tail, turninIn = {}, {}, {}
  local seenDungeon = false
  local head, pend, last = {}, {}, nil -- #789: a BIND stays after the step before it, a HEARTH before the step after it
  for _, a in ipairs(defs) do
    if a.type == "DUNGEON" then seenDungeon = true end
    if not seenDungeon and a.type == "BIND" then
      if last then last.ba = last.ba or {}; last.ba[#last.ba + 1] = a else head[#head + 1] = a end
    elseif not seenDungeon and a.type == "HEARTH" then
      pend[#pend + 1] = a
    elseif seenDungeon or not QSTEP[a.type] then
      for _, h in ipairs(pend) do tail[#tail + 1] = h end
      pend = {}
      tail[#tail + 1] = a
    else
      local it = { s = a, q = a.q, rank = QSTEP[a.type], pos = (a.map and a.x and a.y) and a or nil,
        w = a.type == "COMPLETE" and (tonumber(a.minutes) or 5) * 60 or 15, x = tonumber(a.xp) or 0,
        needs = type(a.needs) == "table" and a.needs or nil }
      if a.type == "TURNIN" then turninIn[a.q] = true end
      if #pend > 0 then it.hb, pend = pend, {} end
      items[#items + 1] = it
      last = it
    end
  end
  for _, h in ipairs(pend) do tail[#tail + 1] = h end
  if #items < 2 then return D.PlaceTail(defs), "guide" end
  local m, px, py = DR.Pos()
  local from = (m and px and py) and { map = m, x = px, y = py } or nil
  local R = DR.Router
  local bid = D.SecBid()
  local okL, lam = pcall(function() return not bid and R and R.Lambda and R:Lambda() end)
  local route = DR.Nav and DR.Nav.route
  lam = bid and 1 / bid or (okL and tonumber(lam) and lam > 0) and lam
    or max(1, (tonumber(route and route.predictedXPH) or 10000) / 3600)
  local N = DR.Nav
  local to
  for _, a in ipairs(tail) do
    if a.type == "DUNGEON" and a.map and a.x and a.y then to = { map = a.map, x = a.x, y = a.y } break end
  end
  local ctx = { from = from, level = myLevel(), xpLeft = max(1, (N and N.MyXPMax and N.MyXPMax() or 1) -
    (N and N.MyXP and N.MyXP() or 0)), lam = lam, tc = {}, turninIn = turninIn, to = to }
  local scA = RP:Score(items, ctx)
  local b = RP:Greedy(items, ctx)
  local scB = RP:Score(b, ctx)
  local seed = scB > scA and b or items
  local c, scC = RP:LocalSearch(seed, ctx)
  local best, name = items, "guide"
  if scB > scA + 1e-6 then best, name = b, "nearest first" end
  if scC > max(scA, scB) + 1e-6 and RP.Valid(c, turninIn) then best, name = c, "local search" end
  local out = {}
  for _, a in ipairs(head) do out[#out + 1] = a end
  for _, it in ipairs(best) do
    for _, a in ipairs(it.hb or {}) do out[#out + 1] = a end
    out[#out + 1] = it.s
    for _, a in ipairs(it.ba or {}) do out[#out + 1] = a end
  end
  for _, a in ipairs(tail) do out[#out + 1] = a end
  return D.PlaceTail(out), name
end

-- #789: the guide's BIND is skipped where you are bound already; its HEARTH when the stone is not ready by then (s.sec:
-- planned seconds into the prep) or lands away from the bind you have there. bind = {map, x, y} or nil.
function D.HearthSkip(s, bind)
  local N = DR.Nav
  local PD, near = N and N.PointDistance, D.K.BIND_SAME_YD
  local function at(a, b)
    local d = a and b and a.map and a.x and a.y and b.map and b.x and b.y and PD and PD(a, b)
    return d ~= nil and d ~= false and d <= near
  end
  if s.type == "BIND" then return at(s, bind) end
  local cd = N and N.HearthCooldown and N.HearthCooldown()
  if cd == nil or cd > (tonumber(s.sec) or 0) then return true end
  return not at(type(s.dest) == "table" and s.dest or nil, bind)
end

-- new #42: the turn-ins dungeon mode adds (a.all: quests the guide left out) go after the run where they cost the
-- least walk (cheapest insertion between the entrance and the guide's turn-ins).
function D.PlaceTail(defs)
  local PD = DR.Nav and DR.Nav.PointDistance
  local dk
  for k, a in ipairs(defs) do if a.type == "DUNGEON" then dk = k break end end
  if not (PD and dk) then return defs end
  local seq, extra = {}, {}
  for k = dk + 1, #defs do
    local a = defs[k]
    if a.all and a.type == "TURNIN" then extra[#extra + 1] = a else seq[#seq + 1] = a end
  end
  if #extra == 0 then return defs end
  local function has(a) return a and a.map and a.x and a.y end
  local function d(a, b)
    if not (has(a) and has(b)) then return 0 end
    return PD(a, b) or 1e6
  end
  local start = defs[dk]
  for _, a in ipairs(extra) do
    local at, best = #seq + 1, nil
    if has(a) then
      for k = 1, #seq + 1 do
        local prev = k == 1 and start or seq[k - 1]
        local nxt = seq[k]
        local cost = d(prev, a) + (nxt and (d(a, nxt) - d(prev, nxt)) or 0)
        if not best or cost < best - 1e-6 then at, best = k, cost end
      end
    end
    tinsert(seq, at, a)
  end
  local out = {}
  for k = 1, dk do out[k] = defs[k] end
  for _, a in ipairs(seq) do out[#out + 1] = a end
  return out
end

-- Put the guide's prep steps (the ones not done yet) in front of the current step.
function D:InsertPrep(key)
  local N, n = DR.Nav, DingRushLog and DingRushLog.nav
  local g = D.Guide(key)
  if not (N and N.route and type(n) == "table" and N.AppendAdhoc and N.ApplyOrder and g and type(g.steps) == "table") then
    return 0
  end
  self:RemovePrep(true)
  -- #171: log quests done inside that the guide doesn't list ride on its run step, their turn-ins after it
  local extra, listed = D.LogQuestsFor(key), {}
  for _, s in ipairs(g.steps) do
    if s.q then listed[s.q] = true end
    for _, q in ipairs(s.type == "DUNGEON" and type(s.quests) == "table" and s.quests or {}) do listed[q] = true end
  end
  -- after the runs that pay (dungeon mode still on), a new plan doesn't send you in again
  local st = self:State()
  local ran = st and st.key == key and (tonumber(st.runs) or 0) > 0 and (self:RunsLeft(key) or 0) <= 0
  local defs = {}
  local bs = N.BindSpot and N:BindSpot()
  local bind = type(bs) == "table" and bs or nil
  for _, s in ipairs(g.steps) do
    local skip = false
    if s.q and s.type == "ACCEPT" then skip = questInLog(s.q) or questDone(s.q)
    elseif s.q and s.type == "COMPLETE" then skip = questDone(s.q) or (N.ObjectivesDone and N.ObjectivesDone(s.q))
    elseif s.q and s.type == "TURNIN" then skip = questDone(s.q)
    elseif s.type == "DUNGEON" then skip = ran
    elseif s.type == "BIND" or s.type == "HEARTH" then skip = D.HearthSkip(s, bind) end
    if s.type == "BIND" then -- the bind's name in GetBindLocation's words, when known: BIND and HEARTH check it
      local nm
      if DR.Moves and DR.Moves.NpcAt then nm = select(2, DR.Moves.NpcAt(s.npc, s.map)) end
      bind = { map = s.map, x = s.x, y = s.y, name = s.at or nm or (skip and bind and bind.name) or nil }
    end
    if not skip then
      local a = copyStep(s, key)
      if s.type == "BIND" then a.at = bind.name end
      if s.type == "HEARTH" and bind and bind.name then a.to = bind.name end
      if s.type == "DUNGEON" then
        local qs = {}
        for _, q in ipairs(type(s.quests) == "table" and s.quests or {}) do qs[#qs + 1] = q end
        for _, q in ipairs(extra) do if not listed[q] then qs[#qs + 1] = q end end
        a.quests = qs
        defs[#defs + 1] = a
        for _, q in ipairs(extra) do
          if not listed[q] then
            defs[#defs + 1] = { type = "TURNIN", q = q, name = N.QuestName and N.QuestName(q) or nil, dprep = key }
          end
        end
      else
        defs[#defs + 1] = a
      end
    end
  end
  -- new #42: every other quest of the dungeon (the ones the guide left out, their breadcrumbs too)
  self.leftOut = D.AddAll(key, g, defs)
  local how
  local zone = DR.Pos()
  local keep = st and st.key == key and type(st.order) == "table" and st.order or nil
  if keep and keep.zone == zone and D.SameKeys(keep.keys, defs) then
    -- new #42: the same block in the same zone keeps its order
    defs, how = D.SortByKeys(defs, keep.keys), keep.how or "kept"
  else
    defs, how = D.OrderPrep(defs)
    if st and st.key == key then st.order = { keys = D.Keys(defs), zone = zone, how = how } end
  end
  n.adhoc = n.adhoc or {}
  local i = n.step or 1
  local steps = {} -- a copy: without a saved order the view is route.steps itself, which AppendAdhoc grows
  for j, st0 in ipairs(N.steps) do steps[j] = st0 end
  local view = {}
  for j = 1, i - 1 do view[#view + 1] = steps[j] end
  for _, a in ipairs(defs) do
    n.adhoc[#n.adhoc + 1] = a
    view[#view + 1] = N.AppendAdhoc(N.route, a)
  end
  for j = i, #steps do view[#view + 1] = steps[j] end
  -- new #42: "/dr dungeon <name>": route quests on the block's way come in where they cost the least
  if st and st.key == key and st.mode ~= "only" then D.OnWay(view, i, #defs, key, st) end
  N:ApplyOrder(view, "dprep", #defs)
  if N.StepChanged then N:StepChanged() end
  self.orderHow = how
  return #defs
end

-- #153: the locals the later parts use (each re-localizes them from D._)
D._.questDone, D._.questInLog, D._.listLine = questDone, questInLog, listLine
