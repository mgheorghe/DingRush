-- Dungeon loot rows (#890, moved out of Inside.lua): a boss's own loot and its world drops (b.world, tools/dungeon.py: items
-- cMaNGOS drops from many npcs at under 2 %), their roll advice and hover lines; the gear card (#175) and the next-boss line use them.
local _, DR = ...
local D = DR.Dungeon
local floor, format, tonumber, tostring, type, ipairs = math.floor, string.format, tonumber, tostring, type, ipairs

-- A boss's loot rows then its world drops: [{item, chance %}], the boss's own table when it has no world drops.
function D.AllLoot(b)
  local own = type(b) == "table" and type(b.loot) == "table" and b.loot or {}
  local w = type(b) == "table" and type(b.world) == "table" and b.world or nil
  if not (w and w[1]) then return own end
  local out = {}
  for _, l in ipairs(own) do out[#out + 1] = l end
  for _, l in ipairs(w) do out[#out + 1] = l end
  out.own = #own
  return out
end

-- Per item of a boss: {item, name, chance, roll, why, up, et, world} (#175: et, the roll etiquette's verdict; #890: world, a world drop)
-- #845: inside a tile build (D.Memo, D.scope set) the advice is the kept one (D.Advised). lazy: only what is kept;
-- out.pending counts the items left out, whose advice D.AdviceWarm makes over the next frames.
function D.BossLoot(b, lazy)
  local out = {}
  local keep = D.scope ~= nil
  local all = D.AllLoot(b)
  local own = all.own or #all
  for k, l in ipairs(all) do
    local item, ch = tonumber(l[1]), tonumber(l[2]) or 0
    if item then
      local a = keep and D.Advised(item, lazy) or nil
      local r
      if a then
        r = { item = item, name = D.ItemName(item), chance = ch, roll = a.roll, why = a.why, up = a.up, et = a.et }
      elseif keep and lazy then
        out.pending = (out.pending or 0) + 1
      else
        local roll, why, up, et = D.RollAdvice(item)
        r = { item = item, name = D.ItemName(item), chance = ch, roll = roll, why = why, up = up, et = et }
      end
      if r then
        r.world = k > own or nil
        out[#out + 1] = r
      end
    end
  end
  return out
end

-- #175: an item's hover line: "Spidertank Oilrag (40%): Greed: ..."; #887: a 0 % chance reads "chance unknown", notUp = "not an upgrade".
function D.LootLine(l, notUp)
  local et = l.et
  local say = notUp and "not an upgrade" or et and et.why and (et.why .. (et.more and (" " .. et.more) or "")) or tostring(l.why or "")
  local pct = floor((tonumber(l.chance) or 0) + 0.5)
  return format("%s (%s): %s", tostring(l.name), pct > 0 and (pct .. "%") or "chance unknown", say)
end

-- #890: "+165 world drops (about 1 % each)": n world drops and their mean chance.
function D.WorldLine(n, sum)
  local avg = n > 0 and sum / n or 0
  return format("+%d world drop%s (about %s %% each)", n, n == 1 and "" or "s",
    avg >= 0.95 and tostring(floor(avg + 0.5)) or format("%.1f", avg))
end

-- #890: a boss's rows into tip: its own drops (isUp given: those not in it read "not an upgrade"), then its world
-- drops as one line; a world drop that is an upgrade keeps its own line (in isUp, shown already; else here).
function D.LootTip(tip, loot, isUp)
  local n, sum = 0, 0
  for _, l in ipairs(loot) do
    if isUp and isUp[l] then
      -- (the caller listed it with its roll)
    elseif not l.world then
      tip[#tip + 1] = D.LootLine(l, isUp ~= nil)
    elseif not isUp and l.up and l.et and l.et.kind ~= "none" then
      tip[#tip + 1] = D.LootLine(l)
    else
      n, sum = n + 1, sum + (tonumber(l.chance) or 0)
    end
  end
  if n > 0 then tip[#tip + 1] = D.WorldLine(n, sum) end
  return tip
end
