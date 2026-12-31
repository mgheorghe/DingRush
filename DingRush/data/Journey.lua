-- The journey in the game (#1410): per level the time played, kills, quests and deaths. The play records leave the saved file
-- once uploaded, so DingRushLog.journey = { from = level, lv = { [level] = { at, k, q, d } } } keeps the sums (at: /played at its start).
local _, DR = ...
local J = {}
DR.Journey = J
local floor, format, tonumber, type = math.floor, string.format, tonumber, type

local K = {
  WHOLE = 60,          -- s into a level when counting began: still the whole level
  DING_SAME = 1,       -- s after a level-up: a kill or quest is the one that gave it
}
J.K = K
local FIELD = { k = "k", kn = "k", qt = "q", dd = "d" }
local level, dingAt, ding       -- the level counted now, GetTime() of its level-up, a level-up that waits for /played

local function store()
  if type(DingRushLog) ~= "table" then return nil end
  local s = DingRushLog.journey
  if type(s) ~= "table" or type(s.lv) ~= "table" then
    s = { from = DR.Num(UnitLevel, "player"), lv = {} }
    DingRushLog.journey = s
  end
  return s
end
local function row(lv)
  local s = store()
  if not (s and lv) then return nil end
  s.lv[lv] = s.lv[lv] or {}
  return s.lv[lv]
end

-- Every record the recorder writes comes by here (Core's DR:Rec).
function J.OnRec(kind)
  if kind == "s" then level, dingAt, ding = DR.Num(UnitLevel, "player"), nil, nil; store(); return end
  local key = FIELD[kind]
  if not (key and level) then return end
  local r = row((dingAt and GetTime() - dingAt < K.DING_SAME and key ~= "d") and level - 1 or level)
  if r then r[key] = (r[key] or 0) + 1 end
end
DR.recJourney = J.OnRec

function J.Dur(sec)
  local m = floor((tonumber(sec) or 0) / 60 + 0.5)
  if m < 60 then return format("%dm", m) end
  return format("%dh %02dm", floor(m / 60), m % 60)
end

-- The levels as rows, oldest first: { level, sec, kills, quests, deaths, now, partial }. partial: counting began inside it.
-- total: /played now; nil leaves the running level without a time.
function J.Rows(total)
  local s, out = store(), {}
  if not s then return out end
  local me = level or DR.Num(UnitLevel, "player") or 1
  for lv = 1, me do
    local r, nxt = s.lv[lv], s.lv[lv + 1]
    if r then
      local stop = lv == me and total or nxt and nxt.at
      out[#out + 1] = { level = lv, sec = r.at and stop and stop >= r.at and stop - r.at or nil, kills = r.k or 0, quests = r.q or 0,
        deaths = r.d or 0, now = lv == me, partial = lv == s.from and s.late or false }
    end
  end
  return out
end

local function count(n, one, many) return format("%d %s", n, n == 1 and one or many) end

-- The chat line for reaching lv, nil when the level before has no time.
function J.Line(lv)
  local rows, was, before = J.Rows(), nil, nil
  for _, r in ipairs(rows) do
    if r.level == lv - 1 then was = r elseif r.level == lv - 2 then before = r end
  end
  if not (was and was.sec) then return nil end
  local out = format("Level %d! Level %d took %s", lv, lv - 1, J.Dur(was.sec))
  if before and before.sec then
    local diff = was.sec - before.sec
    if math.abs(diff) < 60 then out = out .. format(", the same as %d", lv - 2)
    else out = out .. format(", %s %s than %d", J.Dur(math.abs(diff)), diff < 0 and "less" or "more", lv - 2) end
  end
  if was.partial then return out .. "." end
  return out .. format(": %s, %s, %s.", count(was.kills, "kill", "kills"), count(was.quests, "quest", "quests"),
    count(was.deaths, "death", "deaths"))
end

function J.On() return not (DingRushDB and DingRushDB.settings and DingRushDB.settings.journeyLine == false) end

DR:On("PLAYER_LEVEL_UP", DR.Safe("journey", function(_, lv)
  lv = tonumber(DR.Plain(lv))
  if not lv then return end
  level, dingAt, ding = lv, GetTime(), lv
  row(lv)
end))
DR:On("TIME_PLAYED_MSG", DR.Safe("journey", function(_, total, secs)
  total, secs = tonumber(DR.Plain(total)), tonumber(DR.Plain(secs))
  local r = total and secs and row(level)
  if not r then return end
  J.total, J.totalAt = total, GetTime()
  if ding and secs > K.WHOLE then secs = 0 end -- the answer still counts the level before
  if not r.at then
    r.at = floor(total - secs)
    local s = store()
    if not ding and s.from == level then s.late = secs > K.WHOLE or nil end
  end
  local lv = ding
  ding = nil
  if lv and J.On() then
    local line = J.Line(lv)
    if line then DR.Print(line) end
  end
  if J.Refresh then J.Refresh() end
end))
-- /played now, counted on from the last answer.
function J.Total() return J.total and J.total + (GetTime() - J.totalAt) or nil end

-- /dr journey [on | off]
DR.commands.journey = function(rest)
  local what = tostring(rest or ""):lower():match("%S+")
  if what then
    if type(DingRushDB) == "table" and DingRushDB.settings then
      if what == "off" then DingRushDB.settings.journeyLine = false else DingRushDB.settings.journeyLine = nil end -- nil = on
    end
    DR.Print("The level-up line in chat is " .. (J.On() and "on." or "off."))
    return
  end
  if J.Toggle then J.Toggle() end
end
