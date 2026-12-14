-- Talents, the shared reader (#490): the talent trees of a spec group, by position, for the recorder and the gear advice.
local _, DR = ...
local T = {}
DR.Talents = T

local function plain(v) return DR.Plain and DR.Plain(v) or v end

-- A tree's name and the points spent in it (WotLK passes the group last; the fallback reads the old return order).
function T.Tab(tab, group)
  if type(GetTalentTabInfo) ~= "function" then return nil end
  local ok, a, b, c, d, e = pcall(GetTalentTabInfo, tab, false, false, group)
  if not ok then return nil end
  a, b = plain(a), plain(b)
  if type(a) == "string" then return a, tonumber(c) or 0 end
  if type(b) == "string" then return b, tonumber(e) or 0 end
end

-- Every talent with points in a group: { { tab, name, tier, col, rank }, ... } in tab and talent order.
function T.Read(group)
  local out = {}
  if type(GetTalentInfo) ~= "function" then return out end
  local tabs = tonumber(type(GetNumTalentTabs) == "function" and GetNumTalentTabs()) or 3
  for tab = 1, math.min(tabs, 4) do
    local n = 0
    if type(GetNumTalents) == "function" then
      local ok, v = pcall(GetNumTalents, tab, false, false)
      n = ok and tonumber(v) or 0
    end
    for i = 1, n do
      -- WotLK passes the group last; a client that takes the group as the third argument is the fallback.
      local ok, name, _, tier, col, rank = pcall(GetTalentInfo, tab, i, false, false, group)
      if not (ok and type(plain(name)) == "string") then
        ok, name, _, tier, col, rank = pcall(GetTalentInfo, tab, i, group)
      end
      name, rank = plain(name), tonumber(rank) or 0
      if ok and type(name) == "string" and rank > 0 then
        out[#out + 1] = { tab = tab, name = name, tier = tonumber(tier) or 0, col = tonumber(col) or 0, rank = rank }
      end
    end
  end
  return out
end

-- name -> rank, for the gear advice.
function T.Ranks(group)
  local out = {}
  for _, t in ipairs(T.Read(group)) do out[t.name] = t.rank end
  return out
end
