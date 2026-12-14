-- DingRush_Seeds (#13, #122): the warm starts as a seed plugin of DingRush (Plugins.lua, SPEC "Plugin API").
--
-- DingRush_Warm_<A|H>_<lo>_<hi> (tools/warm.py; _<Race> when a bracket is cut per race, X-DingRush-Race) hold the
-- planner's route from a fresh character of each race and class for each level bracket, each in its own function
-- (only the one built costs tables). They are LoadOnDemand and depend on this addon: their Warm.lua hands its
-- routes to DingRushSeeds.AddWarm while it loads. This addon is small and always loaded, so it can pick the one
-- bracket folder a character needs before any of them is loaded (the core knows no brackets).
--
-- Seed(state): a character with no route of its own (a new one, a friend's) gets its race's and class's route for
-- its level: the race's own cut first, else the faction's. A character above the bracket's start gets the route from
-- its first step planned at or above its level (k), with made + k - 1 as the route's stamp. DingRushLog.warm =
-- {name, key, made, k, lo, hi} keeps k, so a /reload gives the same route (the nav state and the #112 "overruled"
-- record hold). route.seed.hi is the bracket's top: a level above it makes the core drop the seed and ask again,
-- which gives the next bracket's route. The steps carry IDs only (no names, no map positions: tools/warm.py); the
-- core resolves them from Questie or the data plugin when the route goes in. The setting warmStart = false turns it
-- off.
local DR = _G.DingRush
local register = _G.DingRush_RegisterPlugin
if not (type(DR) == "table" and DR.Data and type(register) == "function") then return end
local format, ipairs, type, tonumber, tostring, pcall = string.format, ipairs, type, tonumber, tostring, pcall

local S = { sets = {}, said = false }
_G.DingRushSeeds = S

local function say(msg) if DR.Print then DR.Print(msg) end end
local function isLoaded(name)
  local f = DR.Data.Api and DR.Data.Api("IsAddOnLoaded")
  if not f then return false end
  local ok, a = pcall(f, name)
  return ok and a and true or false
end

-- Warm.lua of a DingRush_Warm_* folder, while it loads: meta = {kind = "warm", faction, lo, hi, made, race, keys},
-- routes = {["<raceID>:<CLASS>"] = function() return route end}.
function S.AddWarm(meta, routes)
  if type(meta) ~= "table" or type(routes) ~= "table" then return end
  S.sets[DR.Data.loading or meta.name or "warm"] = { meta = meta, routes = routes }
end

-- The installed warm addon for a level, faction and race: one cut for this race first, else the faction's.
function S.For(level, faction, race)
  local best
  for _, e in ipairs(DR.Data:List()) do
    if e.kind == "warm" and e.faction == faction and e.lo and e.hi and level >= e.lo and level <= e.hi then
      local r = tonumber(e.race)
      if r == race then return e end
      if r == nil then best = best or e end
    end
  end
  return best
end

-- The route of this race and class at `level` (a fresh table), or nil and why. The bracket's other routes are let go.
function S.Build(level, faction, race, class)
  local e = S.For(math.floor(level), faction, race)
  if not e then return nil, format("no warm-start addon for %s level %d", tostring(faction), math.floor(level)) end
  local set = S.sets[e.name]
  if not set then
    if isLoaded(e.name) then return nil, "dropped" end -- its file ran this session and its routes were let go
    local ok, why = DR.Data:Load(e.name)
    if not ok then return nil, tostring(why) end
    set = S.sets[e.name]
    if not set then return nil, "registered nothing (a warm folder of before #13: re-run tools/warm.py --emit)" end
  end
  S.sets[e.name] = nil -- the other races and classes go to the garbage collector
  local key = tostring(race) .. ":" .. class
  local f = type(set.routes) == "table" and set.routes[key] or nil
  local r
  if type(f) == "function" then
    local ok, v = pcall(f)
    if not ok then DR:Error("warm route " .. key, v) end
    r = ok and v or nil
  elseif type(f) == "table" then
    r = f
  end
  if type(r) ~= "table" or type(r.steps) ~= "table" or #r.steps == 0 then
    return nil, "no route for " .. key .. " in " .. e.name
  end
  r.source = "warm"
  r.warm = type(r.warm) == "table" and r.warm or {}
  r.warm.addon, r.warm.key = e.name, key
  r.warm.lo, r.warm.hi = tonumber(r.warm.lo) or e.lo, tonumber(r.warm.hi) or e.hi
  return r, e
end

-- The first step planned at or above `lv` (1 when you are at the route's start), nil when all of it is below.
function S.Cut(r, lv)
  if lv <= (tonumber(r.fromLevel) or 1) + 0.05 then return 1 end
  for i, s in ipairs(r.steps) do
    if (tonumber(s.lvl) or 0) >= lv then return i end
  end
  return nil
end

-- Cut route r at step k: the steps from k, its start level and stamp moved with them.
local function cutAt(r, k)
  if k <= 1 then return r end
  local steps = {}
  for i = k, #r.steps do steps[#steps + 1] = r.steps[i] end
  r.steps = steps
  r.fromLevel = math.floor(tonumber(steps[1] and steps[1].lvl) or tonumber(r.fromLevel) or 1)
  r.made = (tonumber(r.made) or 0) + k - 1
  return r
end

-- The seed contract (Plugins.lua): this character's warm route for state.level, or nil and why.
function S.Seed(st)
  local set = st.settings
  if type(set) == "table" and set.warmStart == false then return nil, "off" end
  local level = tonumber(st.level) or 1
  if level >= 60 then return nil, "level 60" end
  if not (st.race and st.class) then return nil, "race or class unknown" end
  local r, why = S.Build(level, st.faction, st.race, st.class)
  if not r then return nil, why end
  local log = st.log
  local W = type(log) == "table" and log.warm or nil
  local made0, k = tonumber(r.made) or 0, nil
  if type(W) == "table" and W.name == r.warm.addon and W.key == r.warm.key and W.made == made0 then
    k = tonumber(W.k)
  end
  k = k or S.Cut(r, level)
  if not k or k > #r.steps then return nil, "you are past this bracket's route" end
  cutAt(r, k)
  if type(log) == "table" then
    log.warm = { name = r.warm.addon, key = r.warm.key, made = made0, k = k, lo = r.warm.lo, hi = r.warm.hi }
  end
  r.seed = { lo = r.warm.lo, hi = r.warm.hi, key = r.warm.key, addon = r.warm.addon }
  if not S.said then
    S.said = true
    say(format("no route of your own here: a warm start for levels %d-%d is the seed; the live router checks it "
      .. "as you go", r.warm.lo, r.warm.hi))
  end
  return r
end

-- (no faction or level metadata: the installed DingRush_Warm_* folders say what it covers, S.For)
register({ kind = "seed", name = "DingRush_Seeds", version = 1, api = 1, source = "warm", rank = 50, Seed = S.Seed })
