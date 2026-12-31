-- Recorder, group loot (#1450): what came up for a roll in an instance, each roll and who won, by class: a name
-- never leaves the game. Records dr, rr, rw from the game's own roll lines (docs/RECORDS.md).
local _, DR = ...
local Rec = DR.Recorder._.Rec
local tonumber, type, pcall = tonumber, type, pcall
local K = {
  GOT_MIN = 2,  -- quality: a hand-out without a roll is recorded from uncommon up
  WON_SEC = 15, -- s: the winner's "receives loot" line this soon after the win is the same item
}
DR.Recorder.RollK = K

local KIND = { Need = "need", Greed = "greed", Disenchant = "de" }
local won = {} -- [item] = { who, time } of the newest win

local function inside()
  if not DR.session or type(IsInInstance) ~= "function" then return false end
  local ok, yes = pcall(IsInInstance)
  return ok and yes == true
end

-- A chat name as its class token: "you" for the player, "" for someone who is not in the group.
local function who(name)
  if type(name) ~= "string" or name == "" then return "" end
  if name == "You" or name == DR.Plain(UnitName("player")) then return "you" end
  local raid = type(IsInRaid) == "function" and DR.Plain(IsInRaid())
  for i = 1, raid and 40 or 4 do
    local unit = (raid and "raid" or "party") .. i
    local n = DR.Plain(UnitName(unit))
    if type(n) == "string" and (n == name or name:sub(1, #n + 1) == n .. "-") then
      local _, token = UnitClass(unit)
      token = DR.Plain(token)
      return type(token) == "string" and token or ""
    end
  end
  return ""
end

local function itemOf(text) return tonumber(text:match("|Hitem:(%d+)")) end

-- One loot line of the chat inside an instance: true when it was a roll line (a roll, a win, a pass, a hand-out).
function DR.RollLine(msg)
  msg = DR.Plain(msg)
  if type(msg) ~= "string" or not inside() then return false end
  msg = msg:gsub("^|HlootHistory:%d+|h%[.-%]|h:%s*", "")
  msg = msg:gsub("^Loot:%s*", "")
  local item = itemOf(msg)
  local kind, n, rest = msg:match("^(%a+) Roll %- (%d+) for (.+)$")
  if kind and KIND[kind] then
    if item then Rec("rr", item, who(rest:match("|h|r by (.+)$") or rest:match(" by (.+)$")), KIND[kind], tonumber(n)) end
    return true
  end
  local name = msg:match("^(.+) won: ")
  if name then
    if item then
      local w = who(name)
      won[item] = { w, GetTime() }
      Rec("rw", item, w, "won")
    end
    return true
  end
  if msg:find("^Everyone passed on: ") then
    if item then Rec("rw", item, "", "passed") end
    return true
  end
  name = msg:match("^(.+) passed on: ")
  if name then
    if item then Rec("rr", item, who(name), "pass") end
    return true
  end
  name = msg:match("^(.+) receives loot: ")
  if not (name and item) then return false end
  local w, last = who(name), won[item]
  if last and last[1] == w and GetTime() - last[2] <= K.WON_SEC then
    won[item] = nil -- (the win is on record)
  else
    local _, quality = DR.ItemSellQuality(item)
    if (tonumber(quality) or 0) >= K.GOT_MIN then Rec("rw", item, w, "got") end
  end
  return true
end

DR:On("CHAT_MSG_LOOT", function(_, msg) DR.RollLine(msg) end)

-- An item came up for a roll: dr with the game's roll ID.
DR:On("START_LOOT_ROLL", function(_, rollID)
  rollID = tonumber(DR.Plain(rollID))
  if not (rollID and inside() and GetLootRollItemLink) then return end
  local link = DR.Plain(GetLootRollItemLink(rollID))
  local item = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
  if not item then return end
  local _, quality = DR.ItemSellQuality(item)
  Rec("dr", item, rollID, quality)
end)
