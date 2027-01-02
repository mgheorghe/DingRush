-- The way to a plan's goal (#1579): what has to come before it for this character. Pure, as gear/PlanIt.lua is: nothing of
-- the game's, the character and the quest facts come in. The game's side: PlanDeriveGame.lua. Shapes: docs/PLANPOOL.md.
local _, DR = ...
local D = {}
DR.PlanDerive = D

local floor, tonumber, type, pairs, ipairs = math.floor, tonumber, type, pairs, ipairs
local NONE = {}

local K = {
  LINE = 40, -- quests one line is walked back; the longest in the data has 31, a longer one is a fault in it
}
D.K = K

local function list(v) return type(v) == "table" and v or NONE end
local function fits(mask, bit) -- (a race's bit can be 2^33: no bit library)
  mask = tonumber(mask) or 0
  return mask <= 0 or not bit or bit <= 0 or floor(mask / bit) % 2 == 1
end

---------------------------------------------------------------- why not (#1580)
-- The reasons in the order they are asked: fn(q, f, who, facts) -> { state = "waits" or "shut", ... } or nil; what nobody knows is none
local LIST = {
  { "closed", function(_, f) return f.closed and { state = "shut", place = f.closed.place, raid = f.closed.raid } end },
  { "level", function(_, f, who)
    local need = tonumber(f.level) or 0
    return who.level and need > who.level and { state = "waits", level = need } end },
  { "race", function(_, f, who) return not fits(f.races, who.race) and { state = "shut" } end },
  { "class", function(_, f, who) return not fits(f.classes, who.class) and { state = "shut" } end },
  { "standing", function(_, f, who) -- (who.standing: the points, false: never met, nil: can't tell)
    local lo, hi = list(f.minRep), list(f.maxRep)
    local has = who.standing and lo[1] and who.standing(tonumber(lo[1]))
    local need = tonumber(lo[2]) or 0
    if need == 1 then need = 0 end -- (1 is Neutral itself: everyone starts there, as /dr rep reads it)
    if has == false and need > 0 or has and has < need then return { state = "waits", faction = tonumber(lo[1]), need = need, have = has or nil } end
    has = who.standing and hi[1] and who.standing(tonumber(hi[1]))
    need = tonumber(hi[2]) or 0
    return has and has >= need and { state = "shut", faction = tonumber(hi[1]), need = need, have = has, over = true } end },
  { "quest", function(_, f, who)
    local function met(p) return who.done and who.done(p) or list(who.own)[p] end
    for _, p in ipairs(list(f.all)) do if not met(p) then return { state = "waits", quest = p } end end
    local any = list(f.any)
    for _, p in ipairs(any) do if met(p) then return nil end end
    return any[1] and { state = "waits", quest = any[1] } end },
  { "branch", function(_, f, who, facts)
    for _, x in ipairs(f.again and NONE or list(f.excl)) do
      if (who.done and who.done(x) or who.log and who.log(x)) and not (facts(x) or NONE).again then return { state = "shut", quest = x } end
    end end },
  { "skill", function(_, f, who)
    local line, need = tonumber(list(f.skill)[1]), tonumber(list(f.skill)[2]) or 0
    local has = line and who.skill and who.skill(line)
    return has and has < need and { state = "waits", skill = line, need = need, have = has } end },
  { "gate", function(_, f, who)
    for _, g in ipairs(list(f.gates)) do
      if who.gate and who.gate(g) == false then return { state = "waits", any = g } end
    end end },
}

-- Why quest q can't be taken -> { q, why = the reason's name, state, ... }, the first of LIST that fits; nil: nothing known is in
-- the way, or the game said otherwise (done, in the log, seen offered). way: as a part of a way: a shut one before one that
-- waits, and the quests before it are left out, as they are on the way
function D.Why(q, who, facts, way)
  for _, name in ipairs({ "done", "log", "seen" }) do if who[name] and who[name](q) then return nil end end
  local f, waits = facts(q) or NONE, nil
  for _, x in ipairs(LIST) do
    local r = not (way and x[1] == "quest") and x[2](q, f, who, facts) or nil
    if r then
      r.q, r.why = q, x[1]
      if way and r.state == "waits" and who.sub and who.sub(r) then r = nil end -- (#1583: a sub-goal does it)
    end
    if r then
      if not way or r.state == "shut" then return r end
      waits = waits or r
    end
  end
  return waits
end

-- What quest q needs that a sub-goal may do (#1583), onto out: every reason of `standing` and `skill` that waits
local SUB = { standing = true, skill = true }
local function needs(q, who, f, out)
  if who.seen and who.seen(q) then return end
  for _, x in ipairs(LIST) do
    local r = SUB[x[1]] and x[2](q, f, who) or nil
    if r and r.state == "waits" then r.q, r.why = q, x[1]; out[#out + 1] = r end
  end
end

-- The quests before quest q0, onto out
local function quest(q0, who, facts, out)
  local function is(name, q) return who[name] ~= nil and who[name](q) and true or false end
  local own, path, kept, fact, open = list(who.own), {}, {}, {}, {} -- open: what each line on the way down has so far
  local function about(q) fact[q] = fact[q] or facts(q) or NONE; return fact[q] end

  local function coming(p) for _, has in ipairs(open) do if has[p] then return true end end return false end

  -- The line before q, the first first: { { q, opens } }; or nil and what shuts it
  local function before(q, n)
    if kept[q] then return kept[q] end
    local f, out1, has, shut = about(q), {}, {}, nil
    if is("log", q) then return out1 end -- (taken: it needs nothing more)
    local no = D.Why(q, who, about, true)
    if no and no.state == "shut" then return nil, no end
    if own[q] == "raid" then return out1 end -- (PC.OwnQuests: a raid of the plan gives it)
    if n > K.LINE then return nil, { q = q, why = "deep", state = "waits" } end
    path[q], open[#open + 1] = true, has
    local function put(r) if not has[r.q] then has[r.q] = true; out1[#out1 + 1] = r end end
    local function take(p) -- -> what shuts p; nil: it and its line are in
      if path[p] then return { q = p, why = "loop", state = "waits" } end
      local line, no = before(p, n + 1)
      if not line then kept = {} return no end -- (a line kept may lean on the one that is shut)
      for _, r in ipairs(line) do put(r) end
      put({ q = p, opens = q })
      return nil
    end
    for _, p in ipairs(list(f.all)) do
      if not (shut or is("done", p)) then shut = take(p) end
    end
    local any, met = list(f.any), false
    for _, p in ipairs(any) do met = met or is("done", p) end
    if any[1] and not (met or shut) then -- (one is enough: in the log, on the way already, the plan's own, then as listed)
      local first, tried = nil, {}
      for _, ok in ipairs({ function(p) return is("log", p) end, coming, function(p) return own[p] end,
        function() return true end }) do
        for _, p in ipairs(any) do
          if not (met or tried[p]) and ok(p) then
            tried[p] = true
            local no = take(p)
            if no then first = first or no else met = true end
          end
        end
      end
      if not met then shut = first end
    end
    path[q], open[#open] = nil, nil
    if shut then return nil, shut end
    kept[q] = out1
    return out1
  end

  local line, shut = before(q0, 0)
  out.shut, out.quests, out.reason = shut, line or {}, shut
  for i = 1, #out.quests + 1 do
    local q = i > #out.quests and q0 or out.quests[i].q
    local f = about(q)
    if not is("log", q) then
      local need = tonumber(f.level) or 0
      if who.level and need > who.level then out.waits[#out.waits + 1] = { q = q, level = need } end
      for _, g in ipairs(list(f.gates)) do
        local met = nil
        if who.gate then met = who.gate(g) end
        if met ~= true then out.gates[#out.gates + 1] = { q = q, any = g, unknown = met == nil or nil } end
      end
      needs(q, who, f, out.needs)
      out.reason = out.reason or D.Why(q, who, about, true) -- (only one that waits is left)
    end
  end
  out.state = out.reason and out.reason.state or "open"
  return out
end

---------------------------------------------------------------- an item's ways (#1581)
-- Why way w of an item is not open for who, by the quest facts and the run's: gear/PlanIt.lua knows its steps and sources
local function wayWhy(w, who, facts)
  local waits, seen = w.reason, {}
  if w.state == "shut" or not w.steps then return w.reason end
  local function no(r)
    if r and r.state == "shut" then return r end
    waits = waits or r
  end
  if waits and who.sub and who.sub(waits) then w.need, waits = waits, nil end -- (#1583: the standing or skill its seller or recipe asks for)
  local function refused(q) return who.refused and who.refused(q) or nil end
  if w.q then
    local o = quest(w.q, who, facts, { quests = {}, waits = {}, gates = {}, needs = {} })
    w.quests = o.quests
    local r = no(o.reason) or no(refused(w.q))
    for _, x in ipairs(o.quests) do r = r or no(refused(x.q)) end
    if r then return r end
  end
  for _, s in ipairs(w.steps) do
    local q, r = s.q, nil
    if s.t == "dungeon" then r = who.run and no(who.run(s.name))
    elseif q and not (w.q or w.kind == "reputation" or seen[q]) then -- (a quest way was asked whole; a standing has other quests)
      seen[q] = true
      r = no(D.Why(q, who, facts, true)) or no(refused(q))
    end
    if r then return r end
  end
  return waits
end

-- The ways to goal's item, onto out: ways (gear/PlanIt.lua's list, each with state and reason) and pick, the one nobody priced
local function item(goal, who, facts, out)
  local G = DR.GearPlan
  local is = who.shut or function(q) local r = D.Why(q, who, facts, true); return r ~= nil and r.state == "shut" end
  local ask = { shut = is }
  for k, v in pairs(who) do ask[k] = v end
  local ways = G and G.Ways(tonumber(goal.item), ask)
  out.ways = ways or {}
  local known = false
  for _, w in ipairs(out.ways) do known = known or w.steps ~= nil end
  if not known and who.way then out.ways[#out.ways + 1] = who.way(tonumber(goal.item)) end -- (#1586: a dungeon's key, PlanSub.ItemWay)
  for _, w in ipairs(out.ways) do
    w.reason = wayWhy(w, who, facts)
    w.state = w.reason and w.reason.state or "open"
  end
  local w = G and G.Pick(out.ways, goal.via)
  out.pick = w
  if w then out.state, out.reason = w.state, w.reason return out end
  for _, x in ipairs(out.ways) do -- (none has a step to do: one that waits says why, else the first)
    if not w or w.state == "shut" and x.state == "waits" then w = x end
  end
  out.reason = w and w.reason or { why = "noway", state = "shut" }
  out.state = out.reason.state
  return out
end

-- The ways by the goal's kind; #1583 adds its own: fn(goal, who, facts, out) -> out
D.KINDS = {
  quest = function(goal, who, facts, out)
    local q = tonumber(goal.q)
    return q and quest(q, who, facts, out) or nil
  end,
  item = function(goal, who, facts, out) return tonumber(goal.item) and item(goal, who, facts, out) or nil end,
}

-- What comes before goal for character who -> { goal, state, reason, quests, waits, gates, needs, shut; an item's: ways, pick }; nil: a kind it does not know
function D.Derive(goal, who, facts)
  local fn = type(goal) == "table" and D.KINDS[goal.t]
  return fn and fn(goal, who, facts, { goal = goal, quests = {}, waits = {}, gates = {}, needs = {} }) or nil
end
