-- Recorder, time played: the game's own total and level /played, asked at login and each level-up (record pl: #496).
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local floor, tonumber = math.floor, tonumber

local held, lastTotal, lastLevelSecs, askLevel = {}, nil, nil, nil

-- Our own request must not print its chat line: take the event off the chat frames until the answer comes.
local function hide()
  for i = 1, NUM_CHAT_WINDOWS or 10 do
    local f = _G["ChatFrame" .. i]
    if f and f.IsEventRegistered and f:IsEventRegistered("TIME_PLAYED_MSG") then
      f:UnregisterEvent("TIME_PLAYED_MSG")
      held[#held + 1] = f
    end
  end
end
local function restore()
  for i = #held, 1, -1 do held[i]:RegisterEvent("TIME_PLAYED_MSG"); held[i] = nil end
end

function DR:RequestPlayed(level)
  if not RequestTimePlayed then return end
  askLevel = tonumber(level)
  hide()
  RequestTimePlayed()
  C_Timer.After(5, restore) -- no answer: give the chat frames their event back
end

-- The record, only when the value changed since the last one.
function DR:PlayedRecord(total, levelSecs, level)
  total, levelSecs = floor(tonumber(total) or 0), floor(tonumber(levelSecs) or 0)
  if total <= 0 or (total == lastTotal and levelSecs == lastLevelSecs) then return end
  lastTotal, lastLevelSecs = total, levelSecs
  Rec("pl", total, levelSecs, level or askLevel or UnitLevel("player"))
end

DR:On("TIME_PLAYED_MSG", function(_, total, levelSecs)
  restore()
  DR:PlayedRecord(total, levelSecs)
  askLevel = nil
end)
DR:On("PLAYER_LEVEL_UP", function(_, level) DR:RequestPlayed(level) end)
