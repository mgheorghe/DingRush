-- Recorder, the flip counter (#1232): fp = NOW changed with no event behind it, for plans and the leveling router alike.
-- tools/flips.py judges older runs by the same rule from their other records.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = { EVENT_SEC = 10 } -- a change of NOW this soon after an event is the event's (a route is made some s after it)
Recorder.FlipK = K

local GetTime, tostring, type, pairs, ipairs = GetTime, tostring, type, pairs, ipairs
-- how a step ended by itself being done, or by your own click: no flip
local OWN = { done = true, trained = true, bind = true, catchup = true, skip = true, next = true, back = true, ["goto"] = true, leave = true }
local last -- the key NOW had
local how  -- how that step ended
local evT  -- GetTime() of the last event
local pass -- a travel move came between: what was behind it holds for the goal after it

-- Something happened that may change NOW
function DR.FlipEvent() evT = GetTime() end
function DR.FlipEnd(h) how = h end

local function keyOf(s) return tostring(s.type) .. ":" .. tostring(s.q or s.npc or s.name or s.area or "") end

-- NOW is step s -> the source of its route ("live": the leveling router, "code": plans, ...) for the sb record
function DR.FlipStep(s)
  local N = DR.Nav
  local src = N and N.route and N.route.source or nil
  local key, was, h = keyOf(s), last, how
  local ago = evT and GetTime() - evT or nil
  local fine = pass or OWN[h or ""] or (ago and ago <= K.EVENT_SEC) or false
  how = nil
  if s.mkey then pass = fine return src end -- (a bind, Hearthstone or flight that comes or goes is no flip: its goal is NOW)
  last, pass = key, nil
  if not was or was == key or fine then return src end
  local m, x, y = DR.Pos()
  Rec("fp", was, key, src, h, ago and math.floor(ago + 0.5) or nil, m, x, y)
  return src
end

for _, ev in ipairs({ "QUEST_TURNED_IN", "QUEST_ACCEPTED", "QUEST_REMOVED", "ZONE_CHANGED_NEW_AREA", "PLAYER_CONTROL_GAINED",
  "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "GROUP_JOINED", "GROUP_LEFT", "PLAYER_LEVEL_UP", "PLAYER_ENTERING_WORLD" }) do
  DR:On(ev, DR.Safe("flip event", DR.FlipEvent))
end
