-- The roll advice for another class's set (#1040): a piece of it that is an upgrade for you is NEED only when nobody of
-- that class is in the group. Your own class's sets: D.SetRule (dungeon/Inside.lua).
local _, DR = ...
local D = DR.Dungeon
local format, tconcat = string.format, table.concat
local tostring, type, ipairs, pcall = tostring, type, ipairs, pcall

-- True when the set is for other classes than yours: it never counts as your set
function D.ForeignSet(id)
  local S = DR.GearSetLabel
  return S ~= nil and S.Foreign(S.Set(id), D._.classFile())
end

-- The raid's members {name, class}; {} outside one. D.Party knows your own subgroup only.
function D.RaidMembers()
  local out = {}
  if not (IsInRaid and DR.Plain(IsInRaid())) then return out end
  for k = 1, 40 do
    local okE, ex = pcall(UnitExists, "raid" .. k)
    if okE and DR.Plain(ex) then
      local _, _, cls = pcall(UnitClass, "raid" .. k)
      local _, name = pcall(UnitName, "raid" .. k)
      out[#out + 1] = { name = DR.Plain(name), class = DR.Plain(cls) }
    end
  end
  return out
end

-- The first member of one of the classes; unsure: a member whose class is not known yet
local function member(classes, ...)
  local unsure = false
  for _, list in ipairs({ ... }) do
    for _, m in ipairs(list) do
      if type(m.class) ~= "string" then unsure = true end
      for _, c in ipairs(classes) do if m.class == c then return m end end
    end
  end
  return nil, unsure
end

-- The verdict et of D.RollEtiquette for a main-spec upgrade from another class's set, changed in place.
function D.ForeignRoll(et, item, party)
  local S = DR.GearSetLabel
  local row = S and S.Of(item)
  if et.kind ~= "main" or not (row and S.Foreign(row, D._.classFile())) then return end
  local classes, who = S.Classes(row), S.Who(row)
  local m, unsure = member(classes, party, D.RaidMembers())
  if m then
    local whose = #classes == 1 and format("the %s's %s", who, S.What(row, true)) or format("from the %s for %s", S.What(row, true), who)
    et.rule, et.roll = 14, "GREED"
    et.why = format("Greed: it is %s and %s is a %s. Ask before you roll Need.", whose, tostring(m.name or "a member"), m.class:lower())
    return
  end
  et.more = #classes == 1 and who .. " " .. S.What(row, true) or S.What(row) .. " for " .. who
  local names = {}
  for i, c in ipairs(classes) do names[i] = c:lower() end
  et.more = et.more .. (unsure and "." or format("; no %s in the group.", tconcat(names, " or ")))
end
