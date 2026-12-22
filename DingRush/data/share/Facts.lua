-- Share, the world facts (#268): quest, NPC, object and item ids, positions, levels, XP, drops and times,
-- taken from the survey and the quest records. A name, a realm, a guild, an account or chat never gets in.
local _, DR = ...

local Share = DR.Share or {}
DR.Share = Share

local match, sub, find = string.match, string.sub, string.find
local floor, concat = math.floor, table.concat

-- How often to ask, and how much one string holds. Registered in TunablesReg2.lua.
Share.K = {
  every = 604800,     -- s before another prompt after Upload or a week with no Later
  later = 259200,     -- s Later waits
  minFacts = 15,      -- new records before a prompt
  maxFacts = 4000,    -- facts in one string
}

local KEEP = { qg = true, qm = true, tx = true, rs = true, vs = true, tl = true, io = true,
  qo = true, qv = true, lt = true, fl = true }

local function kept(rec)
  return type(rec) == "string" and KEEP[sub(rec, 1, 2)] and sub(rec, 3, 3) == ","
end

-- A plain integer or decimal. No exponent, no leading zero, so a name cannot sneak in as a number.
-- Not DR.U.num: this one refuses an exponent and a leading zero (#268).
local function asNum(s)
  if type(s) ~= "string" then return nil end
  if not (s == "0" or match(s, "^%-?[1-9]%d*$") or match(s, "^%-?0%.%d+$") or match(s, "^%-?[1-9]%d*%.%d+$")) then
    return nil
  end
  local v = tonumber(s)
  if not v or v ~= v then return nil end
  if v == floor(v) and v > -2 ^ 53 and v < 2 ^ 53 then return v end
  return v
end

local function split(s, sep)
  local out, i = {}, 1
  if type(s) ~= "string" or s == "" then return out end
  while true do
    local a, b = find(s, sep, i, true)
    if not a then out[#out + 1] = sub(s, i) break end
    out[#out + 1] = sub(s, i, a - 1)
    i = b + 1
  end
  return out
end

local function flags(s)
  if s == "" then return "" end
  if type(s) == "string" and match(s, "^[trdw]+$") and #s <= 4 then return s end
  return nil
end

local function token(s, pat)
  if type(s) == "string" and match(s, pat) then return s end
  return nil
end

-- A missing number (the game gave none). Json.Encode writes null. Not a guess, and not a name.
local MISSING = 0 / 0

-- Empty is missing; anything else must be a plain number, or the row is refused (a name stays out).
local function optNum(p)
  if p == nil or p == "" then return MISSING, true end
  local v = asNum(p)
  if not v then return nil, false end
  return v, true
end

-- "a:b:c;d:e" -> rows. spec[i] is "n" (number), "o" (number or empty), "f" (flags, may be empty),
-- "t" (a/u/s) or "h" (hop ids). A bad row is left out. A bad hop list drops the hops and keeps the node.
local function rows(s, spec)
  local out = {}
  if type(s) ~= "string" or s == "" or s == "0" then return out end
  for _, item in ipairs(split(s, ";")) do
    if item ~= "" then
      local cell, ok = split(item, ":"), true
      local row = {}
      for i, kind in ipairs(spec) do
        local p = cell[i] or ""
        if kind == "n" then
          local v = asNum(p)
          if not v then ok = false break end
          row[#row + 1] = v
        elseif kind == "o" then
          local v, good = optNum(p)
          if not good then ok = false break end
          row[#row + 1] = v
        elseif kind == "f" then
          local v = flags(p)
          if v == nil then ok = false break end
          row[#row + 1] = v
        elseif kind == "t" then
          local v = token(p, "^[aus]$")
          if not v then ok = false break end
          row[#row + 1] = v
        elseif kind == "h" then
          local list, good = {}, true
          if p ~= "" then
            for _, h in ipairs(split(p, "-")) do
              local v = asNum(h)
              if not v then good = false break end
              list[#list + 1] = v
            end
          end
          row[#row + 1] = good and list or {}
        end
      end
      if ok then out[#out + 1] = row end
    end
  end
  return out
end

local function put(fact, key, v)
  if v ~= nil then fact[key] = v end
end

local function at(fact, f, i)
  put(fact, "map", asNum(f[i]))
  put(fact, "x", asNum(f[i + 1]))
  put(fact, "y", asNum(f[i + 2]))
end

local BUILD = {}

-- f[1] is the kind and f[2] the session time. World fields start at f[3].
function BUILD.qg(f)
  local npc = asNum(f[3])
  if not npc then return nil end
  local offered, active = rows(f[8], { "n", "o", "f" }), rows(f[9], { "n", "n" })
  if #offered == 0 and #active == 0 then return nil end
  local fact = { k = "offer", npc = npc, offered = offered, active = active }
  put(fact, "level", asNum(f[4]))
  at(fact, f, 5)
  return fact
end

function BUILD.qm(f)
  local map, points = asNum(f[3]), rows(f[4], { "n", "n", "n" })
  if not map or #points == 0 then return nil end
  return { k = "area", map = map, points = points }
end

function BUILD.tx(f)
  local npc, nodes = asNum(f[3]), rows(f[6], { "n", "n", "n", "n", "o", "h" })
  if not npc or #nodes == 0 then return nil end
  local fact = { k = "taxi", npc = npc, nodes = nodes }
  put(fact, "map", asNum(f[4]))
  put(fact, "here", asNum(f[5]))
  return fact
end

function BUILD.rs(f)
  local npc, secs = asNum(f[3]), asNum(f[4])
  if not npc or not secs then return nil end
  local fact = { k = "respawn", npc = npc, secs = secs }
  at(fact, f, 5)
  put(fact, "killed", asNum(f[8]))
  put(fact, "spawn", asNum(f[9]))
  put(fact, "yd", asNum(f[10]))
  return fact
end

function BUILD.vs(f)
  local npc = asNum(f[3])
  if not npc then return nil end
  local items = {}
  for _, item in ipairs(split(f[8] or "", ";")) do
    if item ~= "" then
      local cell = split(item, ":")
      local id = asNum(cell[1])
      local price, okp = optNum(cell[2])
      local stack, oks = optNum(cell[3])
      local left, okl = -1, true
      if cell[4] ~= nil and cell[4] ~= "" then left, okl = optNum(cell[4]) end
      if id and okp and oks and okl then items[#items + 1] = { id, price, stack, left } end
    end
  end
  if #items == 0 then return nil end
  local fact = { k = "vendor", npc = npc, items = items }
  put(fact, "level", asNum(f[4]))
  at(fact, f, 5)
  return fact
end

function BUILD.tl(f)
  local npc = asNum(f[3])
  local services = rows(f[11], { "o", "o", "t", "o" })
  if not npc or #services == 0 then return nil end
  local fact = { k = "trainer", npc = npc, services = services }
  put(fact, "level", asNum(f[4]))
  at(fact, f, 5)
  put(fact, "trade", asNum(f[8]))
  put(fact, "used", asNum(f[9]))
  put(fact, "line", asNum(f[10]))
  return fact
end

function BUILD.io(f)
  local inn, map = asNum(f[3]), asNum(f[4])
  if (inn ~= 0 and inn ~= 1) or not map then return nil end
  local fact = { k = "indoors", indoors = inn, map = map }
  put(fact, "x", asNum(f[5]))
  put(fact, "y", asNum(f[6]))
  return fact
end

function BUILD.qo(f)
  local quest, xp = asNum(f[3]), asNum(f[5])
  if not quest or not xp then return nil end
  local fact = { k = "qxp", quest = quest, xp = xp }
  put(fact, "level", asNum(f[4]))
  put(fact, "npc", asNum(f[6]))
  at(fact, f, 7)
  return fact
end

function BUILD.qv(f)
  local quest, xp = asNum(f[3]), asNum(f[5])
  if not quest or not xp then return nil end
  local fact = { k = "handin", quest = quest, xp = xp }
  put(fact, "offered", asNum(f[4]))
  put(fact, "level", asNum(f[6]))
  put(fact, "now", asNum(f[7]))
  return fact
end

function BUILD.lt(f)
  local item = asNum(f[3])
  if not item then return nil end
  local fact = { k = "drop", item = item }
  put(fact, "count", asNum(f[4]))
  local src = asNum(f[5])
  if src then
    fact.src = src
    put(fact, "srckind", token(f[6], "^npc$") or token(f[6], "^object$") or token(f[6], "^item$"))
  end
  put(fact, "sell", asNum(f[7]))
  put(fact, "quality", asNum(f[8]))
  put(fact, "spawn", asNum(f[9]))
  at(fact, f, 10)
  return fact
end

function BUILD.fl(f)
  local mode = token(f[3], "^taxi$") or token(f[3], "^boat$") or token(f[3], "^zeppelin$") or token(f[3], "^tram$")
  local secs = asNum(f[6])
  if not mode or not secs then return nil end
  local fact = { k = "leg", mode = mode, secs = secs }
  put(fact, "from", asNum(f[4]))
  put(fact, "to", asNum(f[5]))
  at(fact, f, 7)
  return fact
end

local function flat(v, buf)
  if type(v) == "table" then
    for i = 1, #v do flat(v[i], buf) end
  elseif v ~= nil then
    buf[#buf + 1] = tostring(v)
  end
end

local KEYS = { "npc", "quest", "item", "src", "map", "x", "y", "level", "xp", "offered", "secs", "mode", "from",
  "to", "indoors", "here", "yd", "active", "points", "nodes", "items", "services" }

local function keyOf(fact)
  local buf = { fact.k }
  for _, k in ipairs(KEYS) do flat(fact[k], buf) end
  return concat(buf, ",")
end

-- The facts in recs (record strings), first of each duplicate, at most limit (Share.K.maxFacts).
function Share.Facts(recs, limit)
  limit = limit or Share.K.maxFacts
  local out, seen, n = {}, {}, 0
  for _, rec in ipairs(type(recs) == "table" and recs or {}) do
    if kept(rec) then
      local f = split(rec, ",")
      local build = BUILD[f[1]]
      local fact = build and build(f) or nil
      if fact then
        local key = keyOf(fact)
        if not seen[key] then
          seen[key] = true
          n = n + 1
          out[n] = fact
          if n >= limit then return out end
        end
      end
    end
  end
  return out
end

-- How many kept records a log holds, stopping once stop is reached (the prompt only needs a threshold).
function Share.Tally(log, stop)
  local n, sessions = 0, type(log) == "table" and type(log.sessions) == "table" and log.sessions or {}
  for i = #sessions, 1, -1 do
    if DR.Recs.IsPacked(sessions[i]) then -- #1026: counted once, by kind, in the blocks
      n = n + DR.Recs.KindCount(sessions[i], KEEP)
      if stop and n >= stop then return n end
    elseif DR.Recs.Has(sessions[i]) then
      for _, rec in DR.Recs.Back(sessions[i]) do
        if kept(rec) then
          n = n + 1
          if stop and n >= stop then return n end
        end
      end
    end
  end
  return n
end

-- Newest sessions first, so a capped string keeps the latest facts.
function Share.FromLog(log, limit)
  local sessions = type(log) == "table" and type(log.sessions) == "table" and log.sessions or {}
  local recs, cap = {}, (limit or Share.K.maxFacts) * 4
  for i = #sessions, 1, -1 do
    if DR.Recs.Has(sessions[i]) then
      for _, rec in DR.Recs.Back(sessions[i]) do
        recs[#recs + 1] = rec
        if #recs >= cap then return Share.Facts(recs, limit) end
      end
    end
  end
  return Share.Facts(recs, limit)
end

-- One plain line for the preview (ids only).
function Share.Line(fact)
  if type(fact) ~= "table" then return "" end
  local k = fact.k
  if k == "offer" then return "npc " .. fact.npc .. " offers quests" end
  if k == "area" then return "objective points" end
  if k == "taxi" then return "flight master " .. fact.npc .. ", " .. #fact.nodes .. " nodes" end
  if k == "respawn" then return "npc " .. fact.npc .. " respawn " .. fact.secs .. " s" end
  if k == "vendor" then return "vendor " .. fact.npc .. ", " .. #fact.items .. " items" end
  if k == "trainer" then return "trainer " .. fact.npc .. ", " .. #fact.services .. " services" end
  if k == "indoors" then return fact.indoors == 1 and "indoors" or "outdoors" end
  if k == "qxp" then return "quest " .. fact.quest .. " offers " .. fact.xp .. " XP" end
  if k == "handin" then return "quest " .. fact.quest .. " handed in for " .. fact.xp .. " XP" end
  if k == "drop" then return "item " .. fact.item .. " dropped" end
  if k == "leg" then return fact.mode .. " leg " .. fact.secs .. " s" end
  return tostring(k)
end

-- Counts by kind, for the prompt.
function Share.Counts(facts)
  local c = {}
  for _, fact in ipairs(facts or {}) do
    local k = fact.k or "?"
    c[k] = (c[k] or 0) + 1
  end
  return c
end
