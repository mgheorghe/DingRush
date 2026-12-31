-- Travel network, zone tricks (#486): a verified trick of DR.TRICKS (TrickData.lua) is a one-way edge of the graph.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local TN = DR.TravelNet
local type, tonumber, ipairs, format = type, tonumber, ipairs, string.format

-- PEN: seconds a trick adds for the chance it goes wrong (a missed jump, a mob on the way); DR.Tunables "Tricks"
TN.TRICK_K = { PEN = 10 }
local K = TN.TRICK_K

local function pt(p)
  if type(p) ~= "table" then return nil end
  local m, x, y = tonumber(p[1]), tonumber(p[2]), tonumber(p[3])
  return (m and x and y) and { m, x, y } or nil
end

-- the verified rows with both ends and their seconds; a list of their own, made again when DR.TRICKS changes
local seen, usable, warps
local function verified()
  local T = DR.TRICKS
  if T == seen then return usable, warps end
  seen, usable, warps = T, {}, false
  for _, r in ipairs(type(T) == "table" and T or NO_LIST) do
    local a, b, sec = pt(r.from), pt(r.to), tonumber(r.sec)
    if type(r) == "table" and r.verified == true and a and b and sec then
      usable[#usable + 1] = { id = r.id, kind = r.kind, side = r.side, a = a, b = b, sec = sec, words = r.words }
      if r.kind == "warp" then warps = true end
    end
  end
  return usable, warps
end

local function level()
  local O = TN._ and TN._.over -- (#625: TN.LegSeconds' imagined level)
  if O and O.level then return O.level end
  return (UnitLevel and tonumber(UnitLevel("player"))) or 1 end
local function hardcore() return DR.Moves and DR.Moves.Hardcore and DR.Moves.Hardcore() or false end
local function warpOff() return DR.Pref and DR.Pref("deathwarp") == false end

-- a warp's death: Moves.DeathSec (the walk to die, the healer, sickness, repair, WARP_PEN), plus WARP_OFF when the
-- deathwarp setting is off (a price, as Nodes.Deathwarp's); nil on a Hardcore realm (never a death on purpose)
local function deathSec()
  if hardcore() then return nil end
  local M, NK = DR.Moves, DR.Nodes and DR.Nodes.K
  local s = (M and M.DeathSec) and M.DeathSec(level(), 0) or 0
  if warpOff() then s = s + ((NK and NK.WARP_OFF) or 3600) end
  return s
end

-- what a warp's price depends on, for the graph's signature, and a walk's danger (#1504); "" when neither is priced
function TN.TrickSig()
  local _, w = verified()
  local d = TN.DangerSig and TN.DangerSig() or ""
  if not w then return d end
  return format("%d:%s:%s", level(), tostring(warpOff()), tostring(hardcore())) .. d
end

-- the edges of your side: { {id, kind, a, b, sec, words} }; sec = the trick's own seconds + PEN (+ the death for a warp)
function TN.TrickEdges(mySide)
  local out = {}
  local list = verified()
  local death
  for _, t in ipairs(list) do
    if not t.side or t.side == mySide then
      local sec = t.sec + K.PEN
      if t.kind == "warp" then
        if death == nil then death = deathSec() or false end
        sec = death and (sec + death) or nil
      end
      if sec then
        out[#out + 1] = { id = t.id, kind = t.kind, a = t.a, b = t.b, sec = sec, words = t.words }
      end
    end
  end
  return out
end
