-- Class mode (#767): /dr class [<class> | off] lists every class quest of a class as whole chains, like the dungeon
-- quests tile (#524): level, giver and zone, reward, your state (another class: none); a row's click is /dr goto quest.
local _, DR = ...
local D = DR.Dungeon
local format, tonumber, tostring, type, ipairs, pcall = string.format, tonumber, tostring, type, ipairs, pcall
local questDone, questInLog = D._.questDone, D._.questInLog

-- token -> class id (its requiredClasses bit) and its QuestDB class sort (zoneOrSort)
local CLASSES = {
  WARRIOR = { id = 1, sort = -81, name = "Warrior" }, PALADIN = { id = 2, sort = -141, name = "Paladin" },
  HUNTER = { id = 3, sort = -261, name = "Hunter" }, ROGUE = { id = 4, sort = -162, name = "Rogue" },
  PRIEST = { id = 5, sort = -262, name = "Priest" }, SHAMAN = { id = 7, sort = -82, name = "Shaman" },
  MAGE = { id = 8, sort = -161, name = "Mage" }, WARLOCK = { id = 9, sort = -61, name = "Warlock" },
  DRUID = { id = 11, sort = -263, name = "Druid" },
}
D.CLASSES = CLASSES

local function myClass()
  local ok, _, token = pcall(UnitClass, "player")
  return ok and type(token) == "string" and token:upper() or nil
end

-- "/dr class [<class> | off]" -> token | "off", or nil and why
function D.ClassParse(rest)
  local w = tostring(rest or ""):lower():match("^%s*(%S*)")
  if w == "off" or w == "stop" or w == "done" then return "off" end
  if w == "" then
    local t = myClass()
    if t and CLASSES[t] then return t end
    return nil, "your class is unknown"
  end
  w = w:gsub("s$", "")
  if CLASSES[w:upper()] then return w:upper() end
  return nil, format("no class called \"%s\"", w)
end

-- #788: how many of the 11 class bits a mask has (3+ is a gear or "everyone but" quest, no class quest)
local function classBits(mask)
  local n = 0
  for i = 0, 10 do if DR.MaskOverlaps(mask, 2 ^ i) then n = n + 1 end end
  return n
end

-- the class's quests: requiredClasses has its bit (and at most one other), or QuestDB files them under its class
-- sort. Cached per QuestDB.
local scan = {}
function D.ClassQuestIds(token)
  local c = CLASSES[token]
  local Q = DR.Data.Quests()
  if not (c and type(Q) == "table" and type(Q.GetAllIds) == "function") then return {} end
  local gen = DR.Data and DR.Data.gen
  if scan.db ~= Q or scan.gen ~= gen then scan = { db = Q, gen = gen } end
  if scan[token] then return scan[token] end
  local ok, ids = pcall(Q.GetAllIds)
  local out, bit = {}, 2 ^ (c.id - 1)
  for _, q in ipairs(ok and type(ids) == "table" and ids or {}) do
    local okC, cls = pcall(Q.Get, q, "requiredClasses")
    local okS, sort = pcall(Q.Get, q, "zoneOrSort")
    cls, sort = okC and tonumber(cls) or 0, okS and tonumber(sort)
    if (cls > 0 and DR.MaskOverlaps(cls, bit) and classBits(cls) < 3) or sort == c.sort then out[#out + 1] = q end
  end
  table.sort(out)
  scan[token] = out
  return out
end

-- a quest's reward line: yours (Live:RewardPick, GearQuest), else the choices
local function rewardLine(q, name, own)
  local okR, r = pcall(D.QuestRewards, q, name)
  if not (okR and type(r) == "table") then return nil end
  if own and r.pick then return r.pick.name end
  local t = {}
  for _, it in ipairs(r.items) do t[#t + 1] = tostring(it.name or ("item " .. it.item)) end
  return #t > 0 and table.concat(t, " / ") or nil
end

-- the model (D.ChainModel's) of token's class quests; own class: your state, your race's quests only
function D.ClassModel(token)
  local c = CLASSES[token]
  if not c then return nil end
  local own = token == myClass()
  local dq, rw = {}, {}
  for _, q in ipairs(D.ClassQuestIds(token)) do
    local f = D.QuestFacts(q)
    if not own or f == nil or f.mine or questDone(q) or questInLog(q) then
      dq[#dq + 1] = q
      if not (own and questDone(q)) then rw[q] = rewardLine(q, f and f.name, own) end
    end
  end
  local m = D.ChainModel("class:" .. token, c.name .. " class", dq, rw, { other = not own, byLevel = true,
    chain = D.WorldChains and D.WorldChains() })
  m.class, m.own = token, own
  return m
end

-- the tile's model while class mode is on, else nil
function D.ClassTile()
  local t = D.classMode
  if not t then return nil end
  local ok, m
  if D.Memo then ok, m = pcall(D.Memo, "classChains", D.ClassModel, t) else ok, m = pcall(D.ClassModel, t) end
  if not ok then DR:Error("class mode", m) return nil end
  return type(m) == "table" and m or nil
end

-- the chat list: one block per chain, each step's line and its reward
function D.ClassLines(m)
  local out = { D.QuestTileCaption(m) .. (m.own and "" or "  |cff808080(another class: no state of yours)|r") }
  if #m.chains == 0 then out[#out + 1] = "  no class quests known"; return out end
  for _, c in ipairs(m.chains) do
    for i, s in ipairs(c.steps) do
      local text = D.QuestStepText(s, i > 1)
      if i > 1 then text = "  <- " .. text:gsub("^%s+", "") end
      if s.reward then text = text .. "  |cff40ff40reward: " .. tostring(s.reward) .. "|r" end
      out[#out + 1] = "  " .. text
    end
  end
  out[#out + 1] = "  Click a row on the card: the way to that quest becomes NOW. /dr class off ends class mode."
  return out
end

local function refresh()
  if D.Dirty then D.Dirty() end
  if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
end

DR.commands.class = function(rest)
  local token, why = D.ClassParse(rest)
  if not token then DR.Print("class: " .. tostring(why) .. ". Use: /dr class [<class> | off]") return end
  if token == "off" then
    D.classMode = nil
    DR.Print("class mode is off")
    return refresh()
  end
  D.classMode = token
  local m = D.ClassModel(token)
  for _, l in ipairs(m and D.ClassLines(m) or {}) do DR.Print(l) end
  refresh()
end
