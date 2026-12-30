-- Live, part (#1395): one NOW errand at a time. The town errand on NOW holds it until done, out of range or ignored; one
-- left undone rests before it may be NOW again, longer each time. Also: another quest's fight on the step's own ground.
local _, DR = ...
local Live = DR.Live
local max, min, huge = math.max, math.min, math.huge
local ipairs, type = ipairs, type
local dist01, inCombat, busy, TR, npcKey = Live._.dist01, Live._.inCombat, Live._.busy, Live._.TR, Live._.npcKey

-- DR.Tunables "ErrandHold"
local H = { ignoreSec = 60, ignoreYd = 10, restSec = 90, restMaxSec = 600, shareYd = 150, shareOutYd = 250 }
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
  -- a destroy frees one slot and the next loot takes it: it rests its first time after each one too
  if how == "done" and h.kind ~= "room" then all[h.kind] = nil return end
  local r = all[h.kind]
  local n = (how == "left" and r and now - r.till < H.restMaxSec) and r.n + 1 or 1
  all[h.kind] = { n = n, till = now + min(H.restMaxSec, H.restSec * 2 ^ (n - 1)) }
end

function Live:ErrandHoldStart(kind, npc, map, now, d)
  local r = DR.Nav and DR.Nav.route
  self.townHold = { kind = kind, npc = npc, key = npc and npcKey(npc), map = map, made = r and r.made, best = d or huge, t = now }
end

-- The hold when it still stands this tick, else nil (ended). present: the errands wanted now, by kind; idle: a break.
function Live:ErrandHeld(present, roomNeed, map, px, py, now, idle)
  rests(self)
  local h = self.townHold
  if not h then return nil end
  if busy() then h.t = now return h end -- (a flight or an instance is no walking away)
  if h.kind == "room" then
    if not roomNeed then self:ErrandHoldEnd(now, "done") return nil end
    if inCombat() then h.t = now end -- (#223: no destroy mid-pull)
  else
    local g = present[h.kind]
    if not g or not g.match(h.npc) then self:ErrandHoldEnd(now, "done") return nil end
    local d = h.map == map and dist01(map, px / 100, py / 100, h.npc.x / 100, h.npc.y / 100)
    if not d or d > max(TR.holdYd, g.reach or 0) then self:ErrandHoldEnd(now, "left") return nil end
    if d <= h.best - H.ignoreYd then h.best, h.t = d, now end
    if idle and d <= TR.idleNearYd then h.t = now end -- (#66: a break near it is its time)
  end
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
