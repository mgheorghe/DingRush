-- Recorder, talents: the talent build of each spec group, when it changes (record tb: docs/RECORDS.md, tools/ingest.py).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = Recorder.K
K.TALENT_DEBOUNCE = 4 -- s after the last talent change before the build is written (5 points spent write one record)
-- #607: at login the client may not have the talents yet (an empty read at level 10+): read again every
-- K.TALENT_RETRY s, at most K.TALENT_TRIES times
K.TALENT_RETRY = 20
K.TALENT_TRIES = 6
K.TALENT_LEVEL = 10 -- the first level with a talent point

local last, pending = {}, false -- group -> { points, list } of the last tb written; a write is already waiting

-- The build of a talent list: "31/20/0" and "tab:tier:column:rank;..." (position, not names: names are localized).
local function build(list)
  local pts, parts, per = {}, {}, {}
  for _, t in ipairs(list) do
    per[t.tab] = (per[t.tab] or 0) + t.rank
    parts[#parts + 1] = t.tab .. ":" .. t.tier .. ":" .. t.col .. ":" .. t.rank
  end
  local tabs = tonumber(type(GetNumTalentTabs) == "function" and GetNumTalentTabs()) or 3
  for tab = 1, math.min(tabs, 4) do pts[tab] = per[tab] or 0 end
  return table.concat(pts, "/"), table.concat(parts, ";"), next(per) ~= nil
end

-- One tb for each group whose build differs from its last tb (a first build with no points is not written).
-- Returns true when some group had points (or a tb was written before), false when the read was empty.
function DR:TalentSnapshot(why)
  local level = UnitLevel("player")
  local seen = false
  local T = DR.Talents
  for g = 1, T.Groups() do
    -- #967: a group the trait API doesn't show is skipped, not read as empty
    local talents
    if T.Traits() then talents = T.Build(g) else talents = T.Read(g) end
    if talents then
      local pts, list, any = build(talents)
      local was = last[g]
      seen = seen or any or was ~= nil
      if (was and (was.pts ~= pts or was.list ~= list)) or (not was and any) then
        local how = (was and not any) and "respec" or why
        last[g] = { pts = pts, list = list }
        Rec("tb", level, how, g, pts, list)
      end
    end
  end
  return seen
end

-- #607: the login read; an empty read at level 10+ (talents not loaded yet) is tried again every K.TALENT_RETRY s,
-- K.TALENT_TRIES times, until one finds points. A character with points unspent everywhere writes its first tb when it spends one.
local tries = 0
function DR:TalentLogin()
  tries = 0
  local function try()
    if DR:TalentSnapshot("login") then return end
    if (tonumber(UnitLevel("player")) or 0) < K.TALENT_LEVEL then return end
    tries = tries + 1
    if tries <= K.TALENT_TRIES then C_Timer.After(K.TALENT_RETRY, DR.Safe("talent build at login", try)) end
  end
  try()
end

local turn = 0 -- the newest timer; a spec switch starts a new one, so the old one never reads half a switch
local function later(why)
  if pending and why ~= "switch" then return end
  turn = turn + 1
  local mine = turn
  pending = true
  C_Timer.After(K.TALENT_DEBOUNCE, DR.Safe("talent build", function()
    if mine ~= turn then return end
    pending = false
    DR:TalentSnapshot(why)
  end))
end
local function points() later("points") end

function DR.TalentReset() last, pending = {}, false end
DR:On("CHARACTER_POINTS_CHANGED", points)
DR:On("PLAYER_TALENT_UPDATE", points)
if C_ClassTalents and C_Traits then DR:On("TRAIT_CONFIG_UPDATED", points) end
-- #967: the trait config can still be the old group's at the event, so that read waits the debounce
DR:On("ACTIVE_TALENT_GROUP_CHANGED", function()
  if DR.Talents.Active() then later("switch") else DR:TalentSnapshot("switch") end
end)
