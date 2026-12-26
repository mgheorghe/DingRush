-- Dungeon, part 3/5: the two modes and the block, a run priced and learned, the runs left.
local _, DR = ...
local D = DR.Dungeon
local min, max = math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tinsert, tconcat, tsort = table.insert, table.concat, table.sort
-- #153: the earlier parts' locals (D._)
local K = D.K
local WORDS, say, myLevel = D._.WORDS, D._.say, D._.myLevel
local fmtK, norm, questDone, questInLog = D._.fmtK, D._.norm, D._.questDone, D._.questInLog
-- The two dungeon modes (#42). "onway" (/dr dungeon <name>, the default): the block first, route accepts and turn-ins on its way
-- come along (D.OnWay). "only" (/dr dungeon! <name>): the block alone, then the route. The block holds every quest (D.AddAll).
D.MODE_TEXT = { onway = "the dungeon first, quests on its way come along",
  only = "only this dungeon: its pickups, the run and its turn-ins, nothing else" }
K.ONWAY_TURNIN_SEC = 45 -- Navigator's NEAR_DETOUR_SEC: a ready turn-in at most this detour off the block's way
K.ONWAY_ACCEPT_YD = 60 -- the live router's K.PICK_YD: a giver this close to the block's way
K.ONWAY_MAX = 4 -- the live router's K.PICK_MAX
K.ONWAY_LOOK = 60 -- route steps after the block looked at
-- guide states that wait (or start inside); #789 post: on the guide's own steps after the run
local GUIDE_LATER = { level = true, after = true, inside = true, post = true }
local QTYPE = { ACCEPT = true, COMPLETE = true, TURNIN = true }

local function stepKey(a) return tostring(a.type) .. ":" .. tostring(a.q or a.name or "") end
function D.Keys(defs)
  local out = {}
  for k, a in ipairs(defs) do out[k] = stepKey(a) end
  return out
end
function D.SameKeys(keys, defs)
  if type(keys) ~= "table" or #keys ~= #defs then return false end
  local set = {}
  for _, k in ipairs(keys) do set[k] = true end
  for _, a in ipairs(defs) do if not set[stepKey(a)] then return false end end
  return true
end
function D.SortByKeys(defs, keys)
  local at = {}
  for k, v in ipairs(keys) do at[v] = at[v] or k end
  local out = {}
  for k, a in ipairs(defs) do out[k] = { a = a, k = at[stepKey(a)] or (#keys + k), o = k } end
  tsort(out, function(x, y) if x.k ~= y.k then return x.k < y.k end return x.o < y.o end)
  for k, x in ipairs(out) do out[k] = x.a end
  return out
end

-- Adds the guide's quests with no step in defs, and their breadcrumbs (guide chain, Questie prerequisites):
-- breadcrumb accepts and turn-ins before the run, the quest on the run step, its turn-in after. Returns the
-- quests that could not be placed ({{q, name, why}}); none added when your settings leave the dungeon out.
function D.AddAll(key, g, defs)
  local N = DR.Nav
  local out = {}
  if not (N and type(g) == "table" and type(g.quests) == "table") then return out end
  if DR.DungeonWanted and not DR.DungeonWanted(key) then return out end
  local dk
  for k, a in ipairs(defs) do if a.type == "DUNGEON" then dk = k break end end
  if not dk then return out end
  local dun = defs[dk]
  dun.quests = type(dun.quests) == "table" and dun.quests or {}
  local have, onRun = {}, {}
  for _, s in ipairs(type(g.steps) == "table" and g.steps or {}) do if s.q then have[stepKey(s)] = true end end
  for _, a in ipairs(defs) do if a.q then have[stepKey(a)] = true end end
  for _, q in ipairs(dun.quests) do onRun[q] = true end
  local pre, post = {}, {}
  local lvl = myLevel()
  local function name(q, dflt)
    return dflt or (N.QuestieName and N.QuestieName(q)) or (N.QuestName and N.QuestName(q)) or ("quest " .. q)
  end
  local function accept(q, nm, needs)
    if have["ACCEPT:" .. q] or questInLog(q) or questDone(q) then return true end
    local sp = N.QuestieStart and N.QuestieStart(q)
    if not (type(sp) == "table" and sp.map and sp.x and sp.y) then return false end
    have["ACCEPT:" .. q] = true
    pre[#pre + 1] = { type = "ACCEPT", q = q, name = nm, npc = sp.npc, object = sp.object, map = sp.map, x = sp.x,
      y = sp.y, needs = needs, all = true, dprep = key }
    return true
  end
  local function turnin(q, nm, list, xp)
    if have["TURNIN:" .. q] or questDone(q) then return end
    have["TURNIN:" .. q] = true
    local a = { type = "TURNIN", q = q, name = nm, xp = (tonumber(xp) or 0) > 0 and xp or nil, all = true, dprep = key }
    local sp = N.QuestieTurnin and N.QuestieTurnin(q)
    if type(sp) == "table" and sp.map and sp.x and sp.y then
      a.npc, a.object, a.map, a.x, a.y = sp.npc, sp.object, sp.map, sp.x, sp.y
    end
    list[#list + 1] = a
  end
  for _, x in ipairs(g.quests) do
    local q = tonumber(x.q)
    local req = tonumber(x.req)
    if q and not questDone(q) and not GUIDE_LATER[x.state] and not (req and req > lvl)
      and not (have["ACCEPT:" .. q] and (have["TURNIN:" .. q] or onRun[q])) then
      local chain, seen = {}, { [q] = true }
      for _, p in ipairs(type(x.chain) == "table" and x.chain or {}) do
        p = tonumber(p)
        if p and not seen[p] then seen[p] = true; chain[#chain + 1] = p end
      end
      local okP, open = pcall(function() return N.OpenPrereqs and N.OpenPrereqs(q) or {} end)
      for _, p in ipairs(okP and type(open) == "table" and open or {}) do
        if not seen[p] then seen[p] = true; chain[#chain + 1] = p end
      end
      local ok, needs, prev = true, {}, nil
      local mark = #pre
      for _, p in ipairs(chain) do
        if not questDone(p) then
          local pn = name(p)
          if not accept(p, pn, prev and { prev } or nil) then ok = false break end
          turnin(p, pn, pre)
          needs[#needs + 1] = p
          prev = p
        end
      end
      ok = ok and accept(q, name(q, x.name), #needs > 0 and needs or nil)
      if ok then
        local need = DR.Goto and DR.Goto.Need and DR.Goto.Need(q) -- #787: the item it needs from outside (#747)
        for _, s in ipairs(need and not need.have and need.steps or {}) do
          s.all, s.dprep = true, key
          s.note = format("before you go in: %s needs the %s", name(q, x.name), tostring(need.name))
          pre[#pre + 1] = s
        end
        if not onRun[q] then dun.quests[#dun.quests + 1] = q; onRun[q] = true end
        -- #409: counted false is an earlier wing (bring it for the boss; turn in after the last wing)
        if x.counted ~= false then turnin(q, name(q, x.name), post, x.xp) end
      else
        for k = #pre, mark + 1, -1 do -- a chain that can't be placed whole goes out whole
          local a = table.remove(pre, k)
          have[stepKey(a)] = nil
        end
        out[#out + 1] = { q = q, name = x.name, why = "no giver known for it or its chain (Questie)" }
      end
    end
  end
  if #pre == 0 and #post == 0 then return out end
  local all = {}
  for k = 1, dk - 1 do all[#all + 1] = defs[k] end
  for _, a in ipairs(pre) do all[#all + 1] = a end
  for k = dk, #defs do all[#all + 1] = defs[k] end
  for _, a in ipairs(post) do all[#all + 1] = a end
  for k = 1, #all do defs[k] = all[k] end
  return out
end

-- "onway": route accepts and turn-ins on the block's way (view[i .. i+nb-1] is the block). A ready turn-in whose detour off a block leg
-- costs at most ONWAY_TURNIN_SEC and pays (#287 D.SecBid: its seconds under its XP x the bid), or an accept within ONWAY_ACCEPT_YD,
-- moves before that leg's stop: at most ONWAY_MAX, cheapest first. Returns the count.
function D.OnWay(view, i, nb, key, st)
  local N = DR.Nav
  local PD = N and N.PointDistance
  if not (PD and nb > 0) then return 0 end
  local function has(s) return type(s) == "table" and s.map and s.x and s.y end
  local m, px, py = DR.Pos()
  local pts = {}
  if m and px and py then pts[1] = { s = nil, p = { map = m, x = px, y = py } } end
  for j = i, i + nb - 1 do
    local s = view[j]
    if has(s) then pts[#pts + 1] = { s = s, p = s } end
  end
  if #pts < 2 then return 0 end
  local speed = (N.RunSpeed and N:RunSpeed()) or 7
  local R = DR.Router
  local bid = D.SecBid and D.SecBid() -- #287: a turn-in pays when its XP x the bid beats the detour's seconds
  local okL, lam = pcall(function() return not bid and R and R.Lambda and R:Lambda() end)
  lam = bid and 1 / bid or (okL and tonumber(lam) and lam > 0) and lam
    or max(1, (tonumber(N.route and N.route.predictedXPH) or 10000) / 3600)
  local quests = type(N.route) == "table" and type(N.route.quests) == "table" and N.route.quests or {}
  local inBlock = {}
  for j = i, i + nb - 1 do local s = view[j]; if s and s.q then inBlock[s.q] = true end end
  local cands = {}
  for j = i + nb, min(#view, i + nb + K.ONWAY_LOOK) do
    local s = view[j]
    local q = s and tonumber(s.q)
    if q and has(s) and not s.dprep and not inBlock[q] and not questDone(q) and (s.type == "ACCEPT" or s.type == "TURNIN") then
      local ready
      if s.type == "TURNIN" then
        ready = questInLog(q) and N.ObjectivesDone and N.ObjectivesDone(q)
      else
        local qi = quests[q] or {}
        ready = not questInLog(q) and not (tonumber(qi.req) and tonumber(qi.req) > myLevel())
          and not (N.OpenPrereqs and #N.OpenPrereqs(q) > 0) and not (N.IsDeferred and N:IsDeferred(q))
      end
      if ready then
        local best, at
        for k = 1, #pts - 1 do
          local a, b = pts[k].p, pts[k + 1].p
          local da, db, ab = PD(a, s), PD(s, b), PD(a, b)
          if da and db and ab then
            local det = max(0, da + db - ab)
            if not best or det < best then best, at = det, pts[k + 1].s end
          end
        end
        if best then
          local ok
          if s.type == "TURNIN" then
            local xp = tonumber(s.xp) or tonumber(quests[q] and quests[q].xp) or 0
            ok = best / speed <= K.ONWAY_TURNIN_SEC and xp > lam * best / speed
          else
            ok = best <= 2 * K.ONWAY_ACCEPT_YD
          end
          if ok then cands[#cands + 1] = { s = s, det = best, at = at, j = j } end
        end
      end
    end
  end
  if #cands == 0 then return 0 end
  tsort(cands, function(a, b) if a.det ~= b.det then return a.det < b.det end return a.j < b.j end)
  local take, n = {}, 0
  for _, c in ipairs(cands) do
    if n >= K.ONWAY_MAX then break end
    take[c.s] = c.at
    n = n + 1
  end
  local out, rest = {}, {}
  for j = 1, i - 1 do out[#out + 1] = view[j] end
  local before = {}
  for s, at in pairs(take) do before[at] = before[at] or {}; tinsert(before[at], s) end
  for _, lst in pairs(before) do
    tsort(lst, function(a, b) return (a._idx or 0) < (b._idx or 0) end)
  end
  for j = i, i + nb - 1 do
    local s = view[j]
    for _, w in ipairs(before[s] or {}) do out[#out + 1] = w end
    out[#out + 1] = s
  end
  for j = i + nb, #view do if not take[view[j]] then rest[#rest + 1] = view[j] end end
  for _, s in ipairs(rest) do out[#out + 1] = s end
  st.onway = { route = N.route and N.route.made, keys = {} }
  for s in pairs(take) do s.onway = key; st.onway.keys[stepKey(s)] = true end
  for k = 1, #out do view[k] = out[k] end
  return n
end

-- Is step s part of dungeon mode's block: its own steps, an on-the-way step let in ("onway" mode)?
function D:InBlock(s, st)
  st = st or self:State()
  if not (st and type(s) == "table") then return false end
  if s.dprep == st.key then return true end
  if st.mode == "only" then return false end
  if s.onway == st.key then return true end
  local o = type(st.onway) == "table" and st.onway or nil
  local N = DR.Nav
  if o and type(o.keys) == "table" and N and N.route and o.route == N.route.made and s.q and o.keys[stepKey(s)] then
    s.onway = st.key -- after a /reload the mark comes back
    return true
  end
  return false
end

-- The quests of the block in the step view (its accepts, turn-ins and the run step's quests): set.
function D:BlockQuests(st)
  st = st or self:State()
  local N = DR.Nav
  local set = {}
  if not (st and N and type(N.steps) == "table") then return set end
  for _, s in ipairs(N.steps) do
    if s.dprep == st.key then
      if s.q then set[s.q] = true end
      for _, q in ipairs(s.type == "DUNGEON" and type(s.quests) == "table" and s.quests or {}) do set[q] = true end
    end
  end
  return set
end

-- Navigator's NearFirst: in "only" mode a near step that is not the block's waits. false in "onway" mode
-- (a near free action is on the way) and with dungeon mode off.
function D:Outside(s, near)
  local st = self:State()
  if not (st and st.mode == "only" and type(s) == "table") then return false end
  if self:InBlock(s, st) then return false end
  local q = tonumber(s.q)
  if q and self:BlockQuests(st)[q] then return false end
  return true
end

-- Navigator's CanJump: may route step k (index ki) not jump steps from..ki-1? true when dungeon mode is on, k is
-- not the block's and an open block step lies between. A near free action may in "onway" mode.
function D:Blocks(Nav, k, ki, from, moving, near)
  local st = self:State()
  if not (st and type(k) == "table" and Nav and type(Nav.steps) == "table") then return false end
  if self:InBlock(k, st) then return false end
  if near and st.mode ~= "only" then return false end
  local q = tonumber(k.q)
  if q and self:BlockQuests(st)[q] then return false end
  for t = from, ki - 1 do
    local s = Nav.steps[t]
    if s and s.dprep == st.key and not (moving and moving[t]) and not Nav:Satisfied(s, false, t) then return true end
  end
  return false
end

-- new #42: puts the block back in front of the route from the current step, whatever moved it. Order: a near free
-- action NearFirst put first, the block's steps (each followed by the route's own copy of it; the run by the
-- objectives it covers), then the rest. A block step the router put off (a gate) stays. Returns the steps moved.
function D:KeepFirst()
  if self.keeping then return 0 end
  local st = self:State()
  local N = DR.Nav
  local n = type(DingRushLog) == "table" and DingRushLog.nav or nil
  if not (st and N and N.route and type(N.steps) == "table" and type(n) == "table" and N.ApplyOrder) then return 0 end
  local i = n.step or 1
  if n.hold == i then return 0 end -- you chose this step (/dr goto, back)
  local key, only = st.key, st.mode == "only"
  local twin, dun = {}, nil
  for j = i, #N.steps do
    local s = N.steps[j]
    if s.dprep == key then
      if s.q and QTYPE[s.type] then twin[stepKey(s)] = twin[stepKey(s)] or s end
      if s.type == "DUNGEON" and not dun then dun = s end
    end
  end
  if not next(twin) and not dun then return 0 end
  local onRun = {}
  for _, q in ipairs(dun and type(dun.quests) == "table" and dun.quests or {}) do onRun[q] = true end
  local head, blk, rest, after = {}, {}, {}, {}
  local lead = true
  for j = i, #N.steps do
    local s = N.steps[j]
    local deferred = s.q and N.IsDeferred and N:IsDeferred(s.q)
    local tw = not s.dprep and s.q and QTYPE[s.type] and (twin[stepKey(s)] or (s.type == "COMPLETE" and onRun[s.q] and dun))
    if tw then
      after[tw] = after[tw] or {}
      tinsert(after[tw], s)
    elseif lead and s._near and (s.dprep == key or not only) and not deferred then
      head[#head + 1] = s
    elseif (s.dprep == key or self:InBlock(s, st)) and not deferred then
      lead = false
      blk[#blk + 1] = s
    else
      lead = false
      rest[#rest + 1] = s
    end
  end
  local view = {}
  for j = 1, i - 1 do view[#view + 1] = N.steps[j] end
  local function put(s)
    view[#view + 1] = s
    for _, t in ipairs(after[s] or {}) do view[#view + 1] = t end
  end
  for _, s in ipairs(head) do put(s) end
  for _, s in ipairs(blk) do put(s) end
  for _, s in ipairs(rest) do put(s) end
  local moved = 0
  for j = i, #view do if view[j] ~= N.steps[j] then moved = moved + 1 end end
  if moved == 0 or #view ~= #N.steps then return 0 end
  self.keeping = true
  local ok, err = pcall(N.ApplyOrder, N, view, "dprep-keep", moved)
  self.keeping = false
  if not ok then error(err, 0) end
  return moved
end

-- #171: the log quests whose objectives are inside dungeon key and not done (Replan.QuestDungeon: Questie's
-- dungeon tag or the quest's zone).
function D.LogQuestsFor(key)
  local out = {}
  local RP, QL, N = DR.Replan, C_QuestLog, DR.Nav
  if not (RP and RP.QuestDungeon and QL and QL.GetInfo) then return out end
  local infos = DR.QuestLogInfos() -- #177: kept per quest log change
  for k = 1, infos.n do
    local info = infos[k]
    local q = info and not info.isHeader and DR.Plain(info.questID)
    if type(q) == "number" and not (N and N.ObjectivesDone and N.ObjectivesDone(q)) then
      local ok, e = pcall(RP.QuestDungeon, q)
      if ok and type(e) == "table" and e.key == key then out[#out + 1] = q end
    end
  end
  return out
end

-- #171: dungeon mode keeps its block first on every new route. A fresh step view without the overlay gets the
-- prep inserted in front of the current step; a view that has it already gets it moved in front (new #42, D:KeepFirst).
-- Returns the steps put in or moved.
function D:EnsurePrep()
  local e = self:Active()
  local N = DR.Nav
  if not (e and N and N.route and type(N.steps) == "table") then return 0 end
  for _, s in ipairs(N.steps) do if s.dprep then return self:KeepFirst() end end
  return self:InsertPrep(e.key)
end

-- #171: the dungeon a target is inside: the target's map is the instance's, or it is a dungeon quest's
-- objective spot (a hunt, the COMPLETE step) with the objectives not done. nil otherwise.
function D.TargetDungeon(Nav, t)
  if C_Map and C_Map.GetMapInfo and t.map then
    local ok, info = pcall(C_Map.GetMapInfo, t.map)
    if ok and type(info) == "table" and tonumber(info.mapType) == 4 and type(info.name) == "string" then
      local d = D.Data()
      for _, e in ipairs(d and d.list or {}) do
        if norm(e.name) == norm(info.name) or norm(e.key) == norm(info.name) then return e end
      end
    end
  end
  local q
  if t.live then
    if t.kind == "hunt" then q = tonumber(t.q) end
  else
    local s = Nav and Nav.Current and Nav:Current()
    if type(s) == "table" and s.type == "COMPLETE" and s.map == t.map and s.x == t.x and s.y == t.y then q = tonumber(s.q) end
  end
  if not q or (Nav.ObjectivesDone and Nav.ObjectivesDone(q)) then return nil end
  local RP = DR.Replan
  if not (RP and RP.QuestDungeon) then return nil end
  local ok, e, inside = pcall(RP.QuestDungeon, q)
  if ok and type(e) == "table" and not inside then return e end
  return nil
end

-- #1165: past the outer door already (in Blackrock Mountain, nearer the portal than its door is): the arrow leads
-- to the portal, not back out to the door.
function D.PastDoor(Nav, e, door)
  local P = Nav and Nav.PointDistance
  local pm, px, py = DR.Pos()
  if not (P and pm and px and py) then return false end
  local portal = { map = tonumber(e.map), x = tonumber(e.x), y = tonumber(e.y) }
  local okY, you = pcall(P, { map = pm, x = px, y = py }, portal)
  local okD, gap = pcall(P, { map = tonumber(door[1]), x = tonumber(door[2]), y = tonumber(door[3]) }, portal)
  you, gap = okY and tonumber(you), okD and tonumber(gap)
  return (you and gap and you < gap) and true or false
end

-- #171: for a target inside a dungeon while you are outside, point the arrow and the Journeys pin at the
-- entrance (else Journeys finds no way). A copy of t with dungeonEntrance set, or nil to keep t.
function D:Redirect(Nav, t)
  if type(t) ~= "table" or not (t.map and t.x and t.y) or t.dungeonEntrance or t.kind == "ride" then return nil end
  local e = D.TargetDungeon(Nav, t)
  if not (e and tonumber(e.map) and tonumber(e.x) and tonumber(e.y)) then return nil end
  local here = self:Here()
  if here and here.key == e.key then return nil end
  local c = {}
  for k, v in pairs(t) do c[k] = v end
  c.map, c.x, c.y = tonumber(e.map), tonumber(e.x), tonumber(e.y)
  local door = type(e.door) == "table" and tonumber(e.door[1]) and e.door or nil -- #294: the way in is the outer door
  if door and D.PastDoor(Nav, e, door) then door = nil end
  if door then c.map, c.x, c.y = tonumber(door[1]), tonumber(door[2]), tonumber(door[3]) end
  c.dungeonEntrance = e.name
  c.title = format("%s (%s entrance)", tostring(t.title or e.name), tostring(e.name))
  return c
end

-- Take the overlay's steps out of the step view (kept in nav.adhoc so the saved order stays valid).
function D:RemovePrep(quiet)
  local N, n = DR.Nav, DingRushLog and DingRushLog.nav
  if not (N and N.route and type(n) == "table" and N.ApplyOrder) then return 0 end
  local view, k = {}, 0
  for _, s in ipairs(N.steps) do
    s.onway = nil -- new #42
    if s.dprep then k = k + 1 else view[#view + 1] = s end
  end
  if k == 0 then return 0 end
  local i = n.step or 1
  local before = 0
  for j = 1, min(i - 1, #N.steps) do if N.steps[j].dprep then before = before + 1 end end
  n.step = max(1, i - before)
  N:ApplyOrder(view, quiet and "dprep-replace" or "dprep-off", k)
  if N.StepChanged then N:StepChanged() end
  return k
end

-- Overlay steps not done yet; collect: only the ones before the DUNGEON step (what's left to pick up).
function D:PrepLeft(collect)
  local N = DR.Nav
  if not N then return 0 end
  local n, k = DingRushLog and DingRushLog.nav, 0
  for j = (n and n.step or 1), #N.steps do
    local s = N.steps[j]
    if s.dprep then
      if collect and s.type == "DUNGEON" then break end
      if not N:Satisfied(s, false, j) then k = k + 1 end
    end
  end
  return k
end

-- mode (new #42): "only" (/dr dungeon! <name>) or "onway" (the default, /dr dungeon <name>)
function D:Start(key, mode)
  local e = D.Entry(key)
  if not e then return false end
  mode = mode == "only" and "only" or "onway"
  local s = { key = e.key, t = time and time() or 0, runs = 0, killed = {}, mode = mode }
  DingRushLog.dungeon = s
  local g = D.Guide(e.key)
  local k = self:InsertPrep(e.key)
  local qxp, nq = D.OpenQuests(g)
  local inBlock = self:BlockQuests(s)
  if k > 0 then -- new #42: every quest of the dungeon is in the block
    nq = 0
    for q in pairs(inBlock) do if not questDone(q) then nq = nq + 1 end end
  end
  local left, keys = self:RunsLeft(e.key)
  local msg = format("Dungeon mode: %s (%s-%s)", e.name, tostring(e.lo or "?"), tostring(e.hi or "?"))
  if k > 0 then
    msg = msg .. format("; the prep guide is in front of your route (%d quest%s, %s XP to collect, the route resumes "
      .. "after the turn-ins)", nq, nq == 1 and "" or "s", fmtK(qxp))
  elseif not (DR.Nav and DR.Nav.route) then
    msg = msg .. "; no route loaded, so no prep steps (the boss and roll advice still work)"
  elseif not g and type(DingRushLog.lpOnly) == "table" and DingRushLog.lpOnly.dungeon == e.key then
    msg = msg .. "; its quests, the run and the hand-ins run as its plan (Plan library)"
  elseif not g then
    msg = msg .. "; no prep guide for it yet (re-run the planner)"
  else
    msg = msg .. "; nothing to collect first"
  end
  say(msg .. "; " .. D.MODE_TEXT[mode]) -- new #42: which mode
  say(e.name .. ": " .. D.RunLine(left, keys))
  local ent, needs = D.EntranceText and D.EntranceText(e), D.NeedsText and D.NeedsText(e) -- #294
  if ent then say(ent) end
  if needs then say(needs) end
  say(mode == "only" and format("Only %s until it is done: /dr dungeon %s lets quests on its way come along", e.name,
    e.key:lower()) or format("Quests on its way come along: /dr dungeon! %s for %s alone", e.key:lower(), e.name))
  if g then
    for _, q in ipairs(type(g.quests) == "table" and g.quests or {}) do
      if q.state == "skip" and not inBlock[tonumber(q.q)] then
        say(format("  skipped: %s - %s", tostring(q.name), tostring(q.why)))
      end
    end
  end
  if DR.RecDecision then pcall(DR.RecDecision, DR, "dungeon-start", nil, nil, e.key .. (mode == "only" and "!" or "")) end
  if DR.Plans then DR.Plans.Changed("started") end -- #1229
  return true
end

function D:Stop(why)
  local s = self:State()
  if not s then return false end
  local e = D.Entry(s.key)
  self:RemovePrep(false)
  DingRushLog.dungeon = nil
  D.rolls = {}
  D.hideRoll()
  say(format("Dungeon mode off: %s%s", e and e.name or tostring(s.key), why and (" (" .. why .. ")") or ""))
  if DR.Plans then DR.Plans.Stopped(s.key) end -- #1229: your other ticked plans go on
  return true
end

-- A run priced by the one model (Model.Dungeon), and learned (#105). D.Learned(key) -> {clear, wait}: the factors Model.Dungeon reads.
-- D.Price prices a run with the live inputs (role wait, travel, open quests and keys, run number, learned factors); rate: XP a second of
-- the alternative (nil: money and gear time count nothing); opts.lam: seconds a copper (nil: money counts nothing).
function D.Learned(key)
  local s = type(DingRushDB) == "table" and type(DingRushDB.dungeonLearn) == "table" and DingRushDB.dungeonLearn
  if not s then return nil end
  local e = key and type(s[key]) == "table" and s[key] or nil
  return { clear = e and e.clear or nil, wait = type(s.wait) == "table" and s.wait or nil }
end

local function learnStore()
  if type(DingRushDB) ~= "table" then return nil end
  DingRushDB.dungeonLearn = type(DingRushDB.dungeonLearn) == "table" and DingRushDB.dungeonLearn or {}
  return DingRushDB.dungeonLearn
end

local function hereSpot()
  if not DR.Pos then return nil end
  local m, x, y = DR.Pos()
  if m and x and y then return { map = m, x = x, y = y } end
  return nil
end

-- #478: the other side's capitals' UiMaps (atlas_dungeons.CAPITAL_UI): a portal on one flags you on any realm
D.CAPITAL_UI = { A = { [1453] = true, [1455] = true, [1457] = true }, H = { [1454] = true, [1456] = true, [1458] = true } }
-- #478: s of risk on the way to e across the other side's land (Model.HostileRisk, the realm setting): the plan's
-- stage facts for e (trip, cap, plv), else e's own (e.free, the portal's map) with the live way as the trip (a bound).
function D.HostileRisk(e, level, travel)
  local M, P = DR.Model, DR.Plan
  if not (M and M.HostileRisk and type(e) == "table") then return 0 end
  local pvp = DR.PvPRealm and DR.PvPRealm() or nil
  local p = P and P.Get and P.Get()
  local seq = type(p) == "table" and type(p.atlas) == "table" and type(p.atlas.seq) == "table" and p.atlas.seq or {}
  for _, a in ipairs(seq) do
    local g = type(a.dg) == "table" and a.dg or nil
    if g and g.key == e.key and (tonumber(g.trip) or g.cap) then return (M.HostileRisk(g.trip, g.cap, level, g.plv, pvp)) end
  end
  local f = UnitFactionGroup and UnitFactionGroup("player")
  local side = f == "Horde" and "H" or "A"
  if not e.free or e.free == "AH" or e.free == side then return 0 end
  local cap = D.CAPITAL_UI[side == "A" and "H" or "A"][tonumber(e.map)] and 1 or 0
  return (M.HostileRisk(tonumber(travel) or 0, cap, level, tonumber(e.hi), pvp))
end

function D.Price(e, level, rate, opts)
  local M = DR.Model
  if not (M and M.Dungeon and type(e) == "table") then return nil end
  opts = opts or {}
  level = tonumber(level) or myLevel()
  local w, role = D.Wait()
  local g = D.Guide(e.key)
  local qxp = g and (D.OpenQuests(g)) or 0
  local gear
  if g and type(g.keys) == "table" and #g.keys > 0 then
    gear = {}
    for _, k in ipairs(D.OpenKeys(g)) do gear[#gear + 1] = { p = k.p, gxp = k.gxp, slot = k.slot } end
  end
  local travel = opts.travel
  if travel == nil and e.map and e.x and e.y then
    local RP = DR.Replan
    local from = opts.from or hereSpot()
    if from and RP and RP.LiveTravel then
      local ok, v = pcall(RP.LiveTravel, from, { map = e.map, x = e.x, y = e.y })
      if ok and tonumber(v) and v >= 0 then travel = v end
    end
  end
  local s = D:State()
  local again = s and s.key == e.key and (tonumber(s.runs) or 0) > 0
  local run = tonumber(opts.run) or ((again and tonumber(s.runs) or 0) + 1)
  -- #110: a run chained at the door (the next group from the board) has no way back; the first run carries it
  local back = tonumber(opts.back) or (again and 0 or nil)
  local risk = not again and D.HostileRisk(e, level, travel) or 0 -- #478: a chained run crosses nothing new
  return M.Dungeon(level, e, { party = 5, role = role, wait = tonumber(w), travel = travel, back = back, quests = qxp,
    risk = risk, gear = gear, rewards = D.RewardUpgrades and D.RewardUpgrades(g) or nil, run = run, rate = rate, lam = tonumber(opts.lam),
    learned = not opts.unlearned and D.Learned(e.key) or nil })
end

function D.Siblings(e)
  local d = D.Data()
  local out = {}
  if not (d and type(e) == "table" and e.instance) then return out end
  for _, x in ipairs(d.list) do if tonumber(x.instance) == tonumber(e.instance) then out[#out + 1] = x end end
  return out
end

-- the bosses of e a run must kill (rares left out) and how many of them run r killed
local function bossesDown(e, r)
  local need, got = 0, 0
  local killed = type(r) == "table" and type(r.killed) == "table" and r.killed or {}
  for _, b in ipairs(type(e) == "table" and type(e.bosses) == "table" and e.bosses or {}) do
    if b.npc and not b.rare then
      need = need + 1
      if killed[b.npc] then got = got + 1 end
    end
  end
  return need, got
end

-- Scarlet Monastery's wings share one instance ID: the wing whose bosses run r killed most of, else e.
function D.WingOf(r, e)
  local best, bg = e, 0
  for _, x in ipairs(D.Siblings(e)) do
    local _, got = bossesDown(x, r)
    if got > bg then best, bg = x, got end
  end
  return best
end

-- When you leave a run with the wing's bosses all down: its seconds against the priced clear (once a run).
function D.LearnRun(r, e)
  local M = DR.Model
  if not (M and M.DungeonLearn and type(r) == "table" and type(e) == "table") or r.learned then return false end
  local wing = D.WingOf(r, e) or e
  local need, got = bossesDown(wing, r)
  if need == 0 or got < need or not (tonumber(r.t) and time) then return false end
  local played = time() - r.t
  if played < 120 then return false end
  local _, _, info = D.Price(wing, myLevel(), nil, { travel = 0, unlearned = true })
  local store = learnStore()
  if not (info and store) then return false end
  r.learned = true
  return M.DungeonLearn(store, wing.key, played, info.clear)
end

-- A run with kills left: the v6 plan counts it once (Plan.Ran prices the next offer).
function D.PlanRan(r, e)
  local P = DR.Plan
  if not (P and P.Ran and type(r) == "table" and type(e) == "table") or r.planRan then return false end
  if not next(type(r.killed) == "table" and r.killed or {}) then return false end
  r.planRan = true
  P.Ran(nil, (D.WingOf(r, e) or e).key)
  return true
end

-- When a run starts after a group search: its seconds looking and forming against the priced wait (once each).
function D.LearnWait()
  local M, R = DR.Model, DR.RoleWait
  local last = R and R.last
  if not (M and M.DungeonLearn and type(last) == "table") or last == D.waitLearned then return false end
  D.waitLearned = last
  if last.kind ~= "dungeon" or last.outcome == "expired" then return false end
  local sec = (tonumber(last.wait) or 0) + (tonumber(last.form) or 0)
  local store = learnStore()
  if sec <= 0 or not store then return false end
  -- Role.lua prices no wait in a full party: ask for the wait as if you had none
  local ok, wm = pcall(R.Wait, R, R.Roles and (R:Roles()) or nil)
  wm = ok and tonumber(wm) or nil
  if not wm then
    local _, role = D.Wait()
    wm = M.DUNGEON.WAIT[role or "dps"] or M.DUNGEON.WAIT.dps
  end
  return M.DungeonLearn(store, nil, nil, nil, sec, wm * 60)
end

-- The runs still worth doing (0-5 minus those done) and the upgrades still missing, best first. Each run is priced fresh (a missed
-- drop is as likely next run): mob XP, open quest XP and per slot the chance of the best missing item; it pays while that beats the
-- run's cost (a clear plus the wait at your route's XP/h; #287 D.SecBid: their seconds at the bid, D.Live).
function D:RunsLeft(key)
  local g = D.Guide(key)
  if not g then return 0, {} end
  local s = self:State()
  local done = (s and s.key == key and tonumber(s.runs)) or 0
  local keys = D.OpenKeys(g)
  local qxp = D.OpenQuests(g)
  local live = D.Live(g, D.Entry(key)) -- #120: a clear and the wait your role has now
  local mob, cost = tonumber(g.mob) or 0, live and live.cost or tonumber(g.cost) or 0
  local byslot, order = {}, {}
  for _, k in ipairs(keys) do
    if not byslot[k.slot] then byslot[k.slot] = {}; order[#order + 1] = k.slot end
    tinsert(byslot[k.slot], k)
  end
  local left = 0
  for j = 1, K.MAX_RUNS - done do
    local v = mob
    if j == 1 then v = v + qxp * (done == 0 and (1 - K.QUEST_LEFT) or 1)
    elseif j == 2 and done == 0 then v = v + qxp * K.QUEST_LEFT end
    for _, sl in ipairs(order) do
      local cs = byslot[sl]
      tsort(cs, function(a, b) return a.gxp > b.gxp end)
      local miss = 1
      for _, c in ipairs(cs) do
        v = v + c.gxp * c.p * miss * (1 - c.p) ^ (j - 1)
        miss = miss * (1 - c.p)
      end
    end
    if v < cost then break end
    left = j
  end
  return left, keys
end

-- "one more run for Grubbis Paws" / "two more runs for X and Y" / "done: back to the route"
function D.RunLine(n, keys)
  n = tonumber(n) or 0
  if n <= 0 then return "done: back to the route" end
  local names = {}
  for k = 1, min(2, #(keys or {})) do names[#names + 1] = tostring(keys[k].name or D.ItemName(keys[k].item)) end
  local what = #names > 0 and (" for " .. tconcat(names, " and ")) or " for its quests"
  return (n == 1 and "one more run" or ((WORDS[n] or "more") .. " more runs")) .. what
end

