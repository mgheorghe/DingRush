-- Live, part (#1395): one NOW errand at a time. The town errand on NOW holds it until done, out of range or ignored; one
-- left undone rests before it may be NOW again, longer each time. Also: another quest's fight on the step's own ground.
-- #1444: a repair passed over waits for a town, and a vendor or trainer that cannot do the errand says who can.
local _, DR = ...
local Live = DR.Live
local max, min, huge, floor = math.max, math.min, math.huge, math.floor
local ipairs, pairs, type, format, tostring = ipairs, pairs, type, string.format, tostring
local dist01, busy, TR, npcKey = Live._.dist01, Live._.busy, Live._.TR, Live._.npcKey
local npcIDFromGUID, lowerFirst = Live._.npcIDFromGUID, Live._.lowerFirst

-- DR.Tunables "ErrandHold"
local H = { ignoreSec = 60, ignoreYd = 10, restSec = 90, restMaxSec = 600, shareYd = 150, shareOutYd = 250, cantSec = 30 }
Live.ERRAND_HOLD = H

-- The hold {kind, key, npc, map, made, best, t} and the rests {kind -> {n, till}}; they go with self.townNow, as the latches.
local function rests(self)
  if self.townHoldOf ~= self.townNow then self.townHold, self.townRest, self.townHoldOf = nil, {}, self.townNow end
  return self.townRest
end

function Live:ErrandRests(kind, now)
  local r = rests(self)[kind]
  return r ~= nil and now < r.till
end

-- how: "left" (walked away, ignored, held back: it rests, twice as long each time), "done", or "moved" (the route has it later)
function Live:ErrandHoldEnd(now, how)
  local all, h = rests(self), self.townHold
  self.townHold = nil
  if not h or how == "moved" then return end
  if how == "done" then all[h.kind] = nil return end
  local r = all[h.kind]
  local n = (r and now - r.till < H.restMaxSec) and r.n + 1 or 1
  -- (#1444: a repair waits for a town besides, Live:ErrandWaits)
  all[h.kind] = { n = n, till = now + min(H.restMaxSec, H.restSec * 2 ^ (n - 1)), wait = h.kind == "repair" or nil }
end

-- #1444: a repair that had NOW and was passed over is a tip until you are in a town or the gear is about to break.
function Live:ErrandWaits(kind)
  local r = rests(self)[kind]
  return r ~= nil and r.wait == true
end
-- A wait ends with its errand (present: the errands wanted now, by kind).
function Live:ErrandWaitsKeep(present)
  local all = rests(self)
  for kind, r in pairs(all) do
    if r.wait and not present[kind] then all[kind] = nil end
  end
end

-- #1444: what has NOW when a window opens: its kind, NPC {id, name, x, y}, map, the hold (nil for a route step) and what it
-- wants: "repair", an item ID, a profession's name or "class". nil when nothing there has a sure test.
local function nowWants(self)
  local h = self.townHold
  if h then
    local k = h.kind
    local want = k == "repair" and k or tonumber(k:match("^quest:(%d+)$")) or k:match("^train:(.+)$") or k:match("^learn:(.+)$")
    if not want or type(h.npc) ~= "table" then return nil end
    return k, h.npc, h.map, h, want
  end
  local N = DR.Nav
  local s, i = nil, nil
  if N and N.route then s, i = N:Current() end
  if not (type(s) == "table" and s.npc and s.x and s.y) then return nil end
  local want
  if s.type == "BUY" and not s.ah then want = tonumber(s.item)
  elseif s.type == "TRAIN" and s.node ~= "weapon" then
    want = s.prof or (DR.Train and DR.Train.IsClassStep and DR.Train:IsClassStep(s) and "class") or nil
  end
  if not want then return nil end
  local ok, name = pcall(function() return _G.NpcDB.Get(s.npc, "name") end)
  return format("step:%s:%s", s.type, tostring(i)), { id = s.npc, name = ok and type(name) == "string" and name or nil, x = s.x, y = s.y },
    s.map, nil, want
end

-- true: the open merchant does not sell the item; false: it does; nil: not every row could be read.
local function lacksItem(item)
  local lacks
  if not (DR.Craft and DR.Craft.MerchantAll) then return nil end
  local ok, full = DR.Craft.MerchantAll(function()
    local n, unread = DR.U.num(DR.U.call(GetMerchantNumItems)) or 0, false
    for i = 1, n do
      local id = DR.U.num(DR.U.call(GetMerchantItemID, i))
      if id == item then lacks = false return end
      unread = unread or not id
    end
    if n > 0 and not unread then lacks = true end
  end)
  if ok and (full or lacks == false) then return lacks end
end

-- The same for the open trainer: each row names its skill line ("Mining"); a class trainer is no profession trainer.
-- A class trainer's window does not say whose class it is, nor a weapon master's what it is: nil.
local function lacksTraining(want)
  local n, trade = DR.U.num(DR.U.call(GetNumTrainerServices)) or 0, DR.U.call(IsTradeskillTrainer)
  local rows, other = 0, 0
  for i = 1, n do
    local ok, a, b, c, d, e = pcall(GetTrainerServiceInfo, i)
    local _, t = DR.U.trainerService(a, b, c, d, e)
    if ok and t then
      local line = DR.U.call(GetTrainerServiceSkillLine, i)
      if line == want then return false end
      rows = rows + 1
      if Live._.PROF_TRAINER[line or ""] then other = other + 1 end
    end
  end
  if rows == 0 or trade == nil then return nil end -- (the list fills about 1 s after the window opens)
  if want == "class" then return trade and true or nil end
  if not trade or other == rows then return true end
end

-- #1444: the window you opened cannot do what NOW wants: it says so, and where the one that can stands. nil: nothing to
-- say; and "unread" when the window's list is not there yet.
function Live:WindowCant(window)
  local kind, to, map0, h, want = nowWants(self)
  self.townCant = nil
  if not kind or (window == "trainer") ~= (type(want) == "string" and want ~= "repair") then return nil end
  local id = npcIDFromGUID(UnitGUID and UnitGUID("npc"))
  if id and want == "class" and DR.Train.Hides(id) then -- #1535
    local text = "Spells you can buy are hidden: tick Available under Settings in the trainer's window"
    self.townCant = { text = text, kind = kind, t = GetTime(), hides = id }
    if Live.MemoClear then Live.MemoClear() end
    DR.Print(text)
    return text
  end
  if not id or id == to.id then return nil end
  local lacks, cant
  if want == "repair" then
    if not CanMerchantRepair then return nil end
    lacks, cant = not DR.Plain(CanMerchantRepair()), "can't repair"
  elseif window == "trainer" then
    lacks, cant = lacksTraining(want), "can't teach " .. (want == "class" and "your class spells" or want)
  else
    local name = DR.Supply and DR.Supply.ItemName and DR.Supply.ItemName(want)
    lacks, cant = lacksItem(want), "doesn't sell " .. (type(name) == "string" and name or "what you need")
  end
  if lacks == nil then return nil, "unread" end
  if not lacks then return nil end
  local name = UnitName and DR.Plain(UnitName("npc"))
  local text = format("%s %s. %s", type(name) == "string" and name or (window == "trainer" and "This trainer" or "This vendor"), cant,
    tostring(to.name or (want == "repair" and "A repairer" or window == "trainer" and "The trainer" or "The vendor")))
  local map, px, py = DR.Pos()
  local d = map and map == map0 and px and dist01(map, px / 100, py / 100, to.x / 100, to.y / 100)
  if d then
    local dir = DR.Hints and DR.Hints.CompassTo and DR.Hints.CompassTo(px, py, to.x, to.y)
    text = text .. format(": %d yd%s", floor(d + 0.5), dir and (" " .. dir) or "")
  end
  local ok, hint = pcall(function() return DR.Hints and DR.Hints.Line and DR.Hints:Line(DR.Nav, nil, { npc = to.id }) end)
  if ok and type(hint) == "table" and type(hint.text) == "string" and hint.text ~= "" then text = text .. ", " .. lowerFirst(hint.text) end
  local now = GetTime()
  if h then h.t = now end -- (a wrong vendor is no walking away)
  self.townCant = { text = text, kind = kind, t = now }
  if Live.MemoClear then Live.MemoClear() end
  DR.Print(text)
  return text
end
-- Its line, while it is fresh and what it was about still has NOW.
function Live:CantLine(now)
  local c = self.townCant
  if not c then return nil end
  local over
  if c.hides then over = not DR.Train.Hides(c.hides) else over = now - c.t > H.cantSec end -- (#1535: until ticked or closed)
  if over or nowWants(self) ~= c.kind then self.townCant = nil return nil end
  return c.text
end

-- At the window, again at +1 s and +3 s while its list is not read and it is still open.
local open
local function look(win, again)
  if open ~= win then return end
  local _, why = Live:WindowCant(win.kind)
  if why == "unread" and again and C_Timer then
    C_Timer.After(again, DR.Safe("live window cant", function() look(win, again == 1 and 2 or nil) end))
  end
end
for ev, kind in pairs({ MERCHANT = "merchant", TRAINER = "trainer" }) do
  DR:On(ev .. "_SHOW", DR.Safe("live window cant", function()
    open = { kind = kind }
    look(open, 1)
  end))
  DR:On(ev .. "_CLOSED", function()
    if open and open.kind == kind then open = nil end
    if kind == "trainer" and Live.townCant and Live.townCant.hides then Live.townCant = nil end
  end)
end

function Live:ErrandHoldStart(kind, npc, map, now, d)
  local r = DR.Nav and DR.Nav.route
  self.townHold = { kind = kind, npc = npc, key = npcKey(npc), map = map, made = r and r.made, best = d or huge, t = now }
end

-- The hold when it still stands this tick, else nil (ended). present: the errands wanted now, by kind; idle: a break.
function Live:ErrandHeld(present, map, px, py, now, idle)
  rests(self)
  local h = self.townHold
  if not h then return nil end
  if busy() then h.t = now return h end -- (a flight or an instance is no walking away)
  local g = present[h.kind]
  if not g or not g.match(h.npc) then self:ErrandHoldEnd(now, "done") return nil end
  local d = h.map == map and dist01(map, px / 100, py / 100, h.npc.x / 100, h.npc.y / 100)
  if not d or d > max(TR.holdYd, g.reach or 0) then self:ErrandHoldEnd(now, "left") return nil end
  if d <= h.best - H.ignoreYd then h.best, h.t = d, now end
  if idle and d <= TR.idleNearYd then h.t = now end -- (#66: a break near it is its time)
  if now - h.t > H.ignoreSec then self:ErrandHoldEnd(now, "left") return nil end
  return h
end

-- Another quest's mobs fought where step s's own are (a spawn of an open objective within shareYd of you): one ground,
-- the step stays NOW. An ad-hoc step's position is only where you stood when it was taken, so its spawns say it.
function Live:SharedGround(s, map, px, py)
  local was = self.sharedStep == s
  self.sharedStep = nil
  if not (type(s) == "table" and s.type == "COMPLETE" and s.q and map and px and py) then return false end
  local lim = was and H.shareOutYd or H.shareYd
  for _, ob in ipairs(self.logOpen and self.logOpen[s.q] or {}) do
    for _, p in ipairs(self:HuntPoints(ob, map)) do
      local d = dist01(map, px / 100, py / 100, p.x / 100, p.y / 100)
      if d and d <= lim then self.sharedStep = s return true end
    end
  end
  return false
end
