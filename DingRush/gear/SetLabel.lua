-- Gear set labels (#1040): what set an item is from and who it is for ("Dungeon set (T0) for Warrior"), from
-- gear/SetLabelData.lua. The tooltip line (gear/Tip.lua) and the roll advice (dungeon/SetRoll.lua) read it.
local _, DR = ...

local S = {}
DR.GearSetLabel = S

local format, tconcat = string.format, table.concat
local tonumber, pairs, ipairs, pcall = tonumber, pairs, ipairs, pcall
local ROLE = { healer = "healing", tank = "tank", dps = "damage" }
-- Kinds that are no name, so they read in small letters inside a sentence
local COMMON = { Dungeon = true, Upgraded = true, Raid = true, Crafted = true, World = true, Reputation = true }

local function each(spans, fn)
  for a, b in (spans or ""):gmatch("(%d+)%-?(%d*)") do
    for id = tonumber(a), tonumber(b) or tonumber(a) do fn(id) end
  end
end

-- {item id = row}, made on the first question; a piece of one spec's version has its own row
local byItem
local function index()
  if byItem then return byItem end
  byItem = {}
  for _, row in pairs(DR.GearSetLabelData or {}) do
    each(row.items, function(id) byItem[id] = row end)
    for _, m in ipairs(row.made or {}) do
      local own = { tier = row.tier, kind = row.kind, cls = row.cls, spec = m.spec, role = m.role }
      each(m.items, function(id) byItem[id] = own end)
    end
  end
  return byItem
end

-- The label row of an item {tier, kind, cls, classes, spec, role}, or nil: no set piece
function S.Of(item) return index()[tonumber(item) or 0] end
function S.Set(id) return (DR.GearSetLabelData or {})[tonumber(id) or 0] end

-- The classes a set is for: {} = nobody in particular
function S.Classes(row) return row and (row.classes or { row.cls }) or {} end

-- True when the set is for other classes than this one
function S.Foreign(row, cls)
  local list = S.Classes(row)
  for _, c in ipairs(list) do if c == cls then return false end end
  return cls ~= nil and #list > 0
end

local function cap(c) return c:sub(1, 1) .. c:sub(2):lower() end

-- "Warrior", "Retribution Paladin", "healing Priest", "Priest, Mage or Warlock"; nil for nobody
function S.Who(row)
  local n = {}
  for i, c in ipairs(S.Classes(row)) do n[i] = cap(c) end
  if #n == 0 then return nil end
  if #n > 1 then
    local last = table.remove(n)
    return tconcat(n, ", ") .. " or " .. last
  end
  if row.spec then return row.spec .. " " .. n[1] .. (row.spec == "Feral" and format(" (%s)", ROLE[row.role]) or "") end
  return (row.role and ROLE[row.role] .. " " or "") .. n[1]
end

-- "Dungeon set (T0)"; inside: as inside a sentence, "dungeon set (T0)"
function S.What(row, inside)
  local kind = row.kind or "Set"
  if inside and (not row.kind or COMMON[kind:match("^%a+")]) then kind = kind:sub(1, 1):lower() .. kind:sub(2) end
  return kind .. (row.tier and format(" (%s)", row.tier) or "")
end

-- The tooltip line: "Dungeon set (T0) for Warrior, not your class"; nil for an item of no set
function S.Line(item)
  local row = S.Of(item)
  local who = row and S.Who(row)
  if not (row and (row.kind or who)) then return nil end
  local ok, _, cls = pcall(UnitClass, "player")
  return S.What(row) .. (who and " for " .. who or "") .. (ok and S.Foreign(row, cls) and ", not your class" or "")
end
