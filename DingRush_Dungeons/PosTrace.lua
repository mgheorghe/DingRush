-- The position trace of a dungeon run (#1375): the estimate every few seconds, the yards run, fights, the floor the map
-- would show and every fix with how far the estimate was off, for tools/dungeon_trace.py. It stays in the account's saved
-- file (DingRushDB.dpos.runs, the last RUNS): nothing uploads it. Records: docs/RECORDS.md "The position trace".
local DR = DingRush
local D = DR.Dungeon
local Pos = D.Pos
local Fight = Pos.Fight

local format, floor, sqrt, type, tostring = string.format, math.floor, math.sqrt, type, tostring
local tremove = table.remove

local Trace = { K = { SEC = 3, MAX = 2000, RUNS = 3, JOIN_SEC = 900 } } -- docs: Loaded.lua
Pos.Trace = Trace
local K = Trace.K

local was = {} -- the estimate after this step's reckoning, before its fixes
local last = {} -- the last p record's values
local run -- the run being written
-- the fixes that place you; the others (fight, room, area) only slide the estimate
local TRUE = { pull = true, kill = true, door = true, npc = true, water = true, you = true, plates = true }

local function yd(v) return v and format("%d", floor(v + 0.5)) or "" end
local function word(s) return s and (tostring(s):gsub("[;\n]", " ")) or "" end
local function epoch() return time and time() or 0 end

local function add(line)
  local s = run.s
  if #s >= K.MAX then run.cut = true; return end
  s[#s + 1] = line
  run.t1 = epoch()
end

local function odo() return yd(Fight.odoOut), yd(Fight.odoIn) end

-- The floor the painted map would show for estimate st, "" without a painting.
local function floorOf(map, st)
  local p = D.PaintData and D.PaintData(map)
  return p and yd(D.PaintMine(map, p, st.x, st.y, st.z)) or ""
end

-- The run to write on: the newest one when it is this map's and younger than JOIN_SEC (a walk back in, a reload), else
-- a new one; runs that hold no true fix make room first.
local function open(map)
  local db = DingRushDB.dpos
  local runs = type(db.runs) == "table" and db.runs or {}
  db.runs = runs
  local r = runs[#runs]
  if r and r.map == map and epoch() - (r.t1 or 0) <= K.JOIN_SEC and epoch() >= (r.t1 or 0) then run = r; return end
  for i = #runs, 1, -1 do if not runs[i].fix then tremove(runs, i) end end
  local a, b = Fight.Factors()
  run = { map = map, t0 = epoch(), t1 = epoch(), v = DR.version, out = a, inn = b, s = {} }
  runs[#runs + 1] = run
  while #runs > K.RUNS do tremove(runs, 1) end
end

local function mark(st)
  local f = type(st.follow) == "table" and st.follow or nil
  was.st, was.x, was.y, was.z, was.r, was.src, was.f, was.at = st, st.x, st.y, st.z, st.r, st.src, f, f and f.at
end

-- One fix: where it put you, and the estimate it replaced with its error (d yards off; a: the fix lies that far ahead of
-- it along its leg). An entry replaces nothing.
local function fix(map, st, entry)
  local o, i = odo()
  local head = format("f;%d;%s;%s;%s;%s;%s;%s;%s;%s;%s", epoch() - run.t0, st.src, word(st.who), yd(st.x), yd(st.y), yd(st.z), yd(st.r),
    o, i, floorOf(map, st))
  if entry or not was.x then add(head); return end
  local a
  if was.f then
    local s, off = Fight.Project(was.f, st.x, st.y)
    if off <= Fight.K.PACK_OFF then a = s - was.at end
  end
  if TRUE[st.src] then run.fix = (run.fix or 0) + 1 end
  add(format("%s;%s;%s;%s;%s;%s;%s;%s", head, yd(was.x), yd(was.y), yd(was.z), yd(was.r), was.src or "",
    yd(sqrt((st.x - was.x) ^ 2 + (st.y - was.y) ^ 2)), yd(a)))
end

-- Before a step's reckoning: a new run or entry, or a place set by hand since the last step.
function Trace.Before(map, st)
  if not st then was.st = nil; return end
  local entry = st.src == "entry" or st.src == "restored"
  if not run or run.map ~= map or (entry and was.st ~= st) then
    open(map)
    last.at = nil
    fix(map, st, true)
  elseif was.st and was.st ~= st and st.src == "you" then
    fix(map, st)
  end
  mark(st)
end

-- After the reckoning: what the fixes of this step are measured against.
function Trace.Mark(st)
  if st and run then mark(st) end
end

-- After the fixes: the fix, if one came; a new leg; a new sub-zone; and the estimate every SEC seconds while something
-- moves, at once when a fight or the source changes.
function Trace.After(map, st, now, zone)
  if not (st and run) then return end
  local t = epoch() - run.t0
  local f = type(st.follow) == "table" and st.follow or nil
  if f and f ~= last.leg then add(format("l;%d;%s;%s", t, yd(f.len), word(f.who))) end
  last.leg = f
  if zone ~= last.zone then add(format("z;%d;%s", t, word(zone))) end
  last.zone = zone
  local new = was.st and (was.st ~= st or was.x ~= st.x or was.y ~= st.y or was.src ~= st.src)
  -- nameplates can fix every step: those count as samples
  if new and st.src ~= "plates" then fix(map, st) end
  local c = UnitIsDeadOrGhost and DR.Plain(UnitIsDeadOrGhost("player")) and 2 or (Fight.on and 1 or 0)
  local ran = Fight.odoOut + Fight.odoIn
  local moved = last.x ~= st.x or last.y ~= st.y or last.ran ~= ran
  if last.at and now >= last.at and c == last.c and st.src == last.src and not (moved and now - last.at >= K.SEC) then mark(st); return end
  local o, i = odo()
  add(format("p;%d;%s;%s;%s;%s;%s;%s;%s;%s;%s;%d;%s", t, yd(st.x), yd(st.y), yd(st.z), yd(st.r), st.src, yd(f and f.at),
    yd(f and f.farAt == f.at and f.far), o, i, c, floorOf(map, st)))
  last.at, last.x, last.y, last.ran, last.c, last.src = now, st.x, st.y, ran, c, st.src
  mark(st)
end

-- For the tests: forget the run in hand.
function Trace.Reset() run, was, last = nil, {}, {} end

for _, k in ipairs({ "Before", "Mark", "After" }) do Trace[k] = DR.Safe("dungeon trace", Trace[k]) end
