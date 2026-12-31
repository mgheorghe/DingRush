-- Dungeon loot rows (#890, moved out of Inside.lua): a boss's own loot and its world drops (b.world, tools/dungeon.py: items
-- cMaNGOS drops from many npcs at under 2 %), their roll advice and hover lines; the gear card (#175) and the next-boss line use them.
local _, DR = ...
local D = DR.Dungeon
local floor, format, tonumber, tostring, type, ipairs = math.floor, string.format, tonumber, tostring, type, ipairs

-- A boss's loot rows then its world drops: [{item, chance %}], the boss's own table when it has no world drops.
function D.AllLoot(b)
  local own = type(b) == "table" and type(b.loot) == "table" and b.loot or {}
  local w = type(b) == "table" and type(b.world) == "table" and b.world or nil
  if not (w and w[1]) then return own end
  local out = {}
  for _, l in ipairs(own) do out[#out + 1] = l end
  for _, l in ipairs(w) do out[#out + 1] = l end
  out.own = #own
  return out
end

-- Per item of a boss: {item, name, chance, roll, why, up, et, world} (#175: et, the roll etiquette's verdict; #890: world, a world drop)
-- #845: inside a tile build (D.Memo, D.scope set) the advice is the kept one (D.Advised). lazy: only what is kept;
-- out.pending counts the items left out, whose advice D.AdviceWarm makes over the next frames.
function D.BossLoot(b, lazy)
  local out = {}
  local keep = D.scope ~= nil
  local all = D.AllLoot(b)
  local own = all.own or #all
  for k, l in ipairs(all) do
    local item, ch = tonumber(l[1]), tonumber(l[2]) or 0
    if item then
      local a = keep and D.Advised(item, lazy) or nil
      local r
      if a then
        r = { item = item, name = D.ItemName(item), chance = ch, roll = a.roll, why = a.why, up = a.up, et = a.et }
      elseif keep and lazy then
        out.pending = (out.pending or 0) + 1
      else
        local roll, why, up, et = D.RollAdvice(item)
        r = { item = item, name = D.ItemName(item), chance = ch, roll = roll, why = why, up = up, et = et }
      end
      if r then
        r.world = k > own or nil
        out[#out + 1] = r
      end
    end
  end
  return out
end

-- #175: an item's hover line: "Spidertank Oilrag (40%): Greed: ..."; #887: a 0 % chance reads "chance unknown", notUp = "not an upgrade".
function D.LootLine(l, notUp)
  local et = l.et
  local say = notUp and "not an upgrade" or et and et.why and (et.why .. (et.more and (" " .. et.more) or "")) or tostring(l.why or "")
  local pct = floor((tonumber(l.chance) or 0) + 0.5)
  return format("%s (%s): %s", tostring(l.name), pct > 0 and (pct .. "%") or "chance unknown", say)
end

-- #890: "+165 world drops (about 1 % each)": n world drops and their mean chance.
function D.WorldLine(n, sum)
  local avg = n > 0 and sum / n or 0
  return format("+%d world drop%s (about %s %% each)", n, n == 1 and "" or "s",
    avg >= 0.95 and tostring(floor(avg + 0.5)) or format("%.1f", avg))
end

-- #890: a boss's rows into tip: its own drops (isUp given: those not in it read "not an upgrade"), then its world
-- drops as one line; a world drop that is an upgrade keeps its own line (in isUp, shown already; else here).
function D.LootTip(tip, loot, isUp)
  local n, sum = 0, 0
  for _, l in ipairs(loot) do
    if isUp and isUp[l] then
      -- (the caller listed it with its roll)
    elseif not l.world then
      tip[#tip + 1] = D.LootLine(l, isUp ~= nil)
    elseif not isUp and l.up and l.et and l.et.kind ~= "none" then
      tip[#tip + 1] = D.LootLine(l)
    else
      n, sum = n + 1, sum + (tonumber(l.chance) or 0)
    end
  end
  if n > 0 then tip[#tip + 1] = D.WorldLine(n, sum) end
  return tip
end

-- The run in progress, its kills and the next boss (#1374): the side you are in first, and an earlier boss still alive
-- counts as skipped only when your group walked past him or he is far. Every map, arrow and line asks here.
-- (In this file, not one of its own: a /reload loads no new file.)
do
local _, DR = ...
local D = DR.Dungeon
local questInLog = D._.questInLog
local tonumber, type, pairs, ipairs, sqrt, abs, huge = tonumber, type, pairs, ipairs, math.sqrt, math.abs, math.huge
local concat = table.concat
local NONE = {}

D.SKIP = { PASS_YD = 40, NEAR_YD = 400, DETOUR_YD = 150, SIDE_MOBS = 3 } -- docs: DingRush_Tuning/TunablesRegD.lua
local K = D.SKIP

-- The run in progress: dungeon mode's (DingRushLog.dungeon.run), else D.free (this session), so the boss
-- advice follows the kills without dungeon mode too.
local function run()
  local s = D:State()
  if not s then return D.free, nil end
  s.run = type(s.run) == "table" and s.run or nil
  return s.run, s
end

-- The side (SideData.lua) npc is on in dungeon key; nil: any side, or not known
local function sideOf(key, npc)
  local d = DR.Sides and DR.Sides.Of(key)
  local v = d and npc and d.npc[npc]
  return v and v > 0 and v or nil
end

local function setSide(r, side)
  r.from = r.from or side -- the side the run began on: which gate you came in by
  if r.side == side then return end
  r.side = side
  local e = r.finished and D.Entry(r.key)
  if e and D.BossLeft(e) then r.finished = nil end -- #1506: crossed to a side with bosses alive
  if D.Dirty then D.Dirty("state") end
end

-- A creature seen inside: the first one of a side names yours; SIDE_MOBS different ones of another side in a row move it.
local other = { n = 0 }
function D.SeeSide(r, key, npc, guid)
  local side = sideOf(key, tonumber(npc))
  if not side then return end
  if not r.side or r.side == side then
    other = { n = 0 }
    return setSide(r, side)
  end
  if other.side ~= side or other.run ~= r then other = { n = 0, side = side, run = r } end
  if not other[guid] then other[guid] = true; other.n = other.n + 1 end
  if other.n >= K.SIDE_MOBS then other = { n = 0 }; setSide(r, side) end
end

function D:Killed(npc)
  npc = tonumber(npc)
  local r = run()
  if not (r and npc) then return end
  r.killed = r.killed or {}
  if not r.killed[npc] then
    r.seq = type(r.seq) == "table" and r.seq or {}
    r.seq[#r.seq + 1] = npc -- the kills in order: where your group has walked
  end
  r.killed[npc] = true
  local side = sideOf(r.key, npc)
  if side then other = { n = 0 }; setSide(r, side) end
end

-- The run's kills for dungeon e ([npc] = true), the set D:NextBoss reads (#783: the map window and the Live line).
function D.RunKilled(e)
  local r = run()
  return (r and type(e) == "table" and (r.key == nil or r.key == e.key) and r.killed) or {}
end

-- A quest boss counts as down once its quest objectives are done.
local function questBossDown(b)
  local N = DR.Nav
  for _, q in ipairs(type(b.quests) == "table" and b.quests or NONE) do
    if questInLog(q) and N and N.ObjectivesDone and N.ObjectivesDone(q) then return true end
  end
  return false
end

local function needsBoss(b)
  for _, q in ipairs(type(b.quests) == "table" and b.quests or NONE) do
    if questInLog(q) then return q end
  end
  return nil
end
D.NeedsBoss = needsBoss -- #902: the map's run list tags these

-- #901: one-of rows (b.one: the Ring of Law's announcer and its six bosses): one of a group down marks all of it down.
function D.OneDown(list, killed)
  local grp
  for _, b in ipairs(list) do
    if b.one and b.npc and killed[b.npc] then grp = grp or {}; grp[b.one] = true end
  end
  if not grp then return killed end
  local out = {}
  for k, v in pairs(killed) do out[k] = v end
  for _, b in ipairs(list) do if b.one and b.npc and grp[b.one] then out[b.npc] = true end end
  return out
end

-- #1508: b.spare = quests that want this boss alive (Princess Moira): with one in your log, seen once per run, never needed.
local function spared(b)
  if not b.spare then return false end
  local r = run()
  for _, q in ipairs(b.spare) do
    if questInLog(q) then
      if r then r.spared = r.spared or {}; r.spared[b.npc] = true end
      return true
    end
  end
  return (r and r.spared and r.spared[b.npc]) and true or false
end
D.Spared = spared

local function plain(b) return not b.trash and not b.rare and not b.optional and b.npc ~= nil and not spared(b) end

local function nodeOf(map, b)
  local g = b and DR.DungeonWalk and DR.DungeonWalk[map]
  local n = g and g.b and g.b[b.npc]
  if not n and b and D.WalkNearest and D.BossAnchor then n = D.WalkNearest(map, D.BossAnchor(map, b)) end
  return n
end

-- The entrance the walk to node to began at: the one nearest a boss of side from, else nearest to
local function entrance(map, list, key, from, to)
  local best, bd = nil, huge
  local function try(node)
    for _, en in ipairs(node and DR.DungeonWalk[map].en or NONE) do
      local _, yd = D.WalkPath(map, node, en)
      if yd and yd < bd then best, bd = en, yd end
    end
  end
  for _, b in ipairs(from and list or NONE) do
    if b.npc and sideOf(key, b.npc) == from then try(nodeOf(map, b)) end
  end
  if not best then try(to) end
  return best
end

-- The bosses before index last your group has not walked past and that are near the last kill or on the way to boss nx.
-- Judged from the kills' places alone, never the position estimate, so the named boss changes only with a kill.
local function reachable(map, e, r, walk, last, nx)
  local g, list, out, passed = DR.DungeonWalk[map], e.bosses, {}, {}
  local at, by = nil, {}
  for _, b in ipairs(list) do if b.npc then by[b.npc] = b end end
  for _, npc in ipairs(walk) do
    local to = nodeOf(map, by[npc])
    local path = to and D.WalkPath(map, at or entrance(map, list, e.key, r.from, to), to)
    if path then passed[#passed + 1] = path end
    at = to or at
  end
  local nn = nodeOf(map, nx)
  local _, ahead = D.WalkPath(map, at, nn)
  local n, z = g.n, g.z or NONE
  for i = 1, last - 1 do
    local b = list[i]
    local c = plain(b) and nodeOf(map, b)
    local _, yd = D.WalkPath(map, at, c)
    if yd then
      local off = huge
      for _, path in ipairs(passed) do
        for _, k in ipairs(path) do
          local dx, dy = n[2 * k - 1] - n[2 * c - 1], n[2 * k] - n[2 * c]
          off = math.min(off, sqrt(dx * dx + dy * dy) + 2 * abs((z[k] or 0) - (z[c] or 0)))
        end
      end
      local _, on = D.WalkPath(map, c, nn)
      out[i] = off > K.PASS_YD and (yd <= K.NEAR_YD or (on and ahead and yd + on - ahead <= K.DETOUR_YD)) or nil
    end
  end
  return out
end

local memo = {}
local function kept(e, r, killed, last, nx)
  local map = tonumber(e.instance)
  if not (nx and D.WalkPath and DR.DungeonWalk and DR.DungeonWalk[map]) then return NONE end
  local walk = {}
  for _, npc in ipairs(type(r.seq) == "table" and r.seq or NONE) do if killed[npc] then walk[#walk + 1] = npc end end
  if #walk == 0 then walk[1] = e.bosses[last].npc end
  local sig = concat(walk, ",") .. "/" .. last .. "/" .. nx.npc .. "/" .. (r.from or 0)
  if memo.list ~= e.bosses or memo.sig ~= sig then
    memo.list, memo.sig, memo.out = e.bosses, sig, reachable(map, e, r, walk, last, nx)
  end
  return memo.out
end

-- #1506: bosses that only a puzzle, an item or an event off the way brings (dungeon_boss_places.json: Atal'alarion's
-- statues, the Avatar of Hakkar's summoning, Kirtonos's brazier); Goto.BOSS_ITEM adds Gahz'rilla.
D.ABSENT = { [8580] = true, [8443] = true, [10506] = true }

-- D.BossesLeft(e) -> the bosses of your side this run can still kill, a one-of group once. Never a rare, one that may
-- not be there or a spared one; an optional one only for a quest in your log. A side not known, yours or his, counts.
function D.BossesLeft(e)
  local r = run()
  local list = type(e.bosses) == "table" and e.bosses or NONE
  local killed = D.OneDown(list, D.RunKilled(e))
  local item = DR.Goto and DR.Goto.BOSS_ITEM or NONE
  local out, grp = {}, {}
  for _, b in ipairs(list) do
    local npc = b.npc
    if npc and not (b.trash or b.rare or D.ABSENT[npc] or item[npc]) and (not b.optional or needsBoss(b))
      and not killed[npc] and not questBossDown(b) and not spared(b) and not (b.one and grp[b.one]) then
      local s = sideOf(e.key, npc)
      if not (s and r and r.side and s ~= r.side) then
        out[#out + 1] = b
        if b.one then grp[b.one] = true end
      end
    end
  end
  return out
end

-- nil: the run is over.
function D.BossLeft(e) return D.BossesLeft(e)[1] end

-- "2 bosses left: Hamhock, Bazil Thredd" and its short form, nil when none is.
function D.LeftText(e)
  local list, names = D.BossesLeft(e), {}
  if #list == 0 then return nil end
  for _, b in ipairs(list) do names[#names + 1] = tostring(b.name) end
  local n = #list == 1 and "1 boss left" or (#list .. " bosses left")
  return n .. ": " .. concat(names, ", "), n
end

-- #901: whether D:NextBoss names boss b (index i, from = D.LastDown) once it is the first alive; the route's bosses.
function D.WillName(b, i, from)
  if b.trash or b.rare or questBossDown(b) or spared(b) then return false end
  local need = needsBoss(b) ~= nil
  if b.optional and not need then return false end
  if type(from) ~= "table" then return i > (from or 0) or need end
  return not from.off[i] and (i > from.last or from.keep[i] or need) and true or false
end

-- The index of the last plain boss you killed (0 when none), on side when given.
local function lastDown(list, killed, key, side)
  local at = 0
  for i, b in ipairs(list) do
    if plain(b) and killed[b.npc] and (not side or sideOf(key, b.npc) == side) then at = i end
  end
  return at
end

-- D.LastDown(list, killed) -> from, last. last: the index of the last plain boss you killed; those before it still alive
-- were skipped (#115). from is for D.WillName: last, or {last, keep, off} with the earlier bosses to go back for (keep)
-- and those of another side while yours has one left (off).
function D.LastDown(list, killed)
  local last = lastDown(list, killed)
  local e = D:Here() or D:Active()
  local r = run()
  if not (e and e.bosses == list and type(r) == "table" and (r.key == nil or r.key == e.key)) then return last, last end
  local side = r.side
  local mine = side and lastDown(list, killed, e.key, side) or last
  local nx -- the next boss ahead on your side: none, the run is over there and nobody is sent back
  for i = mine + 1, #list do
    local b = list[i]
    if not nx and plain(b) and not killed[b.npc] and not questBossDown(b) and (not side or sideOf(e.key, b.npc) == side) then nx = b end
  end
  local near = mine > 0 and nx and kept(e, r, killed, mine, nx) or NONE
  local from, open = { last = mine, keep = {}, off = {} }, false
  for i, b in ipairs(list) do
    local s = sideOf(e.key, b.npc)
    if near[i] and s == sideOf(e.key, nx.npc) then from.keep[i] = true end
    if side and s == side and not (b.npc and killed[b.npc]) and D.WillName(b, i, from) then open = true end
  end
  if side then
    from.last = last
    for i, b in ipairs(list) do
      local s = sideOf(e.key, b.npc)
      if s == side then from.keep[i] = from.keep[i] or i > mine or nil elseif s and open then from.off[i] = true end
    end
  end
  return from, side and open and mine or last
end

-- The next boss in kill order that isn't down: required bosses, plus optional ones a quest in your log needs.
function D:NextBoss(e)
  e = e or self:Here() or self:Active()
  if not e then return nil end
  local list = type(e.bosses) == "table" and e.bosses or {}
  local killed = D.OneDown(list, D.RunKilled(e))
  local from = D.LastDown(list, killed)
  for i, b in ipairs(list) do
    if not (b.npc and killed[b.npc]) and D.WillName(b, i, from) then
      return b, i
    end
  end
  return nil
end

-- D.NearestLeft(e) -> boss, walk node: with no D:NextBoss left to name, the living boss of your side with the shortest walk
-- from the last kill (#1462). A guess for the position estimate alone; nothing names it as the next boss.
local left = {}
function D.NearestLeft(e)
  local map, r = tonumber(e.instance), run()
  local list, seq = type(e.bosses) == "table" and e.bosses or NONE, type(r) == "table" and r.seq
  if not (type(seq) == "table" and seq[1] and (r.key == nil or r.key == e.key) and D.WalkPath and DR.DungeonWalk and DR.DungeonWalk[map]) then return nil end
  local sig = concat(seq, ",") .. "/" .. (r.side or 0)
  if left.list == list and left.sig == sig then return left.boss, left.node end
  left = { list = list, sig = sig }
  local killed, at, best = D.OneDown(list, r.killed or NONE), nil, huge
  for _, b in ipairs(list) do if b.npc and b.npc == seq[#seq] then at = nodeOf(map, b) end end
  for _, b in ipairs(at and list or NONE) do
    local s = b.npc and sideOf(e.key, b.npc)
    if plain(b) and not killed[b.npc] and not questBossDown(b) and not (s and r.side and s ~= r.side) then
      local node = nodeOf(map, b)
      local _, yd = D.WalkPath(map, at, node)
      if yd and yd < best then best, left.boss, left.node = yd, b, node end
    end
  end
  return left.boss, left.node
end

-- #153: the locals the later parts use
D._.run, D._.questBossDown, D._.needsBoss = run, questBossDown, needsBoss
end
