-- The ways to a plan's item (#1581): which one the plan goes, by the time each takes from here, held until another is well
-- faster or it shuts. The ways: PlanDerive.lua and gear/PlanIt.lua. docs/PLANPOOL.md, "An item's ways".
local _, DR = ...
local Nav, PC, Pool, D = DR.Nav, DR.PlanCode, DR.PlanPool, DR.PlanDerive
local G = DR.GearPlan
local W = {}
Pool.Ways = W

local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, next, select = math.floor, next, select
local turnedIn = Nav._.turnedIn
local NONE = {}

local K = {
  DROP = 0.05, -- a drop whose chance the data does not have counts as this one (tools/gear_plans.py UNKNOWN_DROP)
}
W.K = K

---------------------------------------------------------------- the ways
-- Is this an item goal still to reach
local function open(v) return type(v) == "table" and type(v.goal) == "table" and v.goal.t == "item" and not PC.GoalMet(v.goal) end

-- This character for the ways: PlanDerive's `who` with what gear/PlanIt.lua asks for
function W.Who(own)
  local who = G.Who()
  for k, v in pairs(D.Who(own)) do who[k] = v end
  who.gold = DR.Num and DR.Num(GetMoney) or nil
  who.price = function(id) return DR.Craft.AHPrice(id) end
  who.run = function(name)
    local e = { t = "dungeon", name = name }
    local no = select(2, PC.WhyNot(e))
    if no and no.why ~= "key" then return no end
    local key = DR.PlanSub.RunNeed(e, true) -- (#1583: with a way to the key it is a sub-goal, not a reason)
    if key then return not DR.PlanSub.Has(key) and key or nil end
    return no
  end
  who.way = DR.PlanSub.ItemWay
  who.refused = function(q)
    local e = Pool.Shut.Refusal(q)
    return e and { q = q, why = "refused", state = "shut", text = Pool.Shut.Text(q, e) } or nil
  end
  return who
end

-- The ways of payload v's item now: PlanDerive's answer. no: { [way key] = why it failed in the pool }
function W.Ask(v, no)
  local has = G.Load()
  local out = D.Derive({ t = "item", item = v.goal.item, via = v.via }, W.Who(), D.Facts)
  if not (has or out.pick) then
    return { ways = {}, state = "waits", reason = { why = "noway", state = "waits", text = "the DingRush_Gear_Time folder is not installed" } }
  end
  for _, w in ipairs(no and out.ways or NONE) do
    if no[w.key] then w.state, w.reason = "shut", no[w.key] end
  end
  return out
end

-- The states of the ways in one text: another one means that the plan may have to change its way
local function signOf(out)
  local t = {}
  for i, w in ipairs(out.ways) do t[i] = w.key .. ":" .. w.state .. (w.unsure and "?" or "") end
  return table.concat(t, " ")
end

---------------------------------------------------------------- its price
-- The seconds way w takes from `from`, with its gold as time and a drop as often as its chance asks; nil and why: the pool
-- can't play it
function W.Price(w, from)
  local live = DingRushLog.lpOnly
  DingRushLog.lpOnly = nil -- (what the run in hand had is not this way's)
  local ok, sec, why = pcall(function()
    local P = Pool.Build({ { pid = "look", name = "look", v = { v = PC.VERSION, order = "router", steps = w.steps }, done = {}, goes = { need = w.need } } }, {}, {})
    if P.stops.look then return nil, P.stops.look end
    local sec = Pool.Cost.Of(Pool.FirstOrder({ tasks = P.tasks, from = from }), from)
    for _, x in ipairs(P.tasks) do
      if x.type == "DUNGEON" and w.chance then
        local p = w.chance > 0 and w.chance / 10000 or K.DROP
        sec = sec + (1 / p - 1) * Pool.Cost.Work(x)
      elseif x.type == "BUY" and x.item then
        local each = x.ah and DR.Craft.AHPrice(x.item) or not x.ah and DR.Craft.VendorPrice(x.item) or nil
        if each then sec = sec + DR.Plan.CopperSec(each * (tonumber(x.count) or 1), Nav.MyLevel(), "nodes") end
      end
    end
    return sec
  end)
  DingRushLog.lpOnly = live
  if not ok then DR:Error("plan ways", sec) return nil end
  return sec, why
end

local function herePt()
  local m, x, y = DR.Pos()
  return m and x and y and { map = m, x = x, y = y } or nil
end

-- The way to go of out.ways: the open ones priced, the fastest taken; of those no worse than it by Hold.Margin the one in use
-- (key) goes first, then the code's `via`, then the Gear page's order. None open: the one in use while it waits, else the pick
function W.Choose(out, key, via)
  local list, from = {}, herePt()
  local best, used, left
  for _, w in ipairs(out.ways) do
    if G.Class(w) == 1 then list[#list + 1] = w end
    if w.key == key and G.Class(w) then used = w end
  end
  if #list == 0 then return used or G.Pick(out.ways, via) end
  if #list == 1 then return list[1] end
  if used and G.Class(used) ~= 1 then used = nil end
  if not from or DR.TravelNet and DR.TravelNet.Waits() then return used or G.Pick(list, via) end -- (no price yet: nothing to compare)
  for _, w in ipairs(list) do
    local why
    w.sec, why = W.Price(w, from)
    if why then w.state, w.reason, left = "shut", why.reason or { why = "noway", state = "shut", text = why.why }, true
    elseif w.sec and (not best or w.sec < best.sec) then best = w end
  end
  if left then return W.Choose(out, key, via) end
  if not best then return used or G.Pick(list, via) end
  local near = {}
  for _, w in ipairs(list) do
    if w.sec and w.sec - best.sec <= DR.PlanHold.Margin(w.sec) then
      if w == used then return w end
      near[#near + 1] = w
    end
  end
  return G.Pick(near, via)
end

---------------------------------------------------------------- the plan
-- A way in words: "quest reward, 18 quests", "a drop in Scholomance", "craft it", "buy it at the auction house"
function W.Words(w)
  if w.q then
    local n = #(w.quests or NONE) + 1
    return format("quest reward, %d quest%s", n, n == 1 and "" or "s")
  end
  if w.kind == "ah" then return "buy it at the auction house" end
  if w.kind == "craft" then return "craft it" end
  local s = w.steps and w.steps[#w.steps]
  for _, e in ipairs(w.kind == "key" and w.steps or NONE) do
    if e.t == "dungeon" then return (w.drop and "a drop in " or "a run of ") .. tostring(e.name) end
  end
  if s and s.t == "dungeon" then return "a drop in " .. tostring(s.name) end
  local name = s and s.npc and DR.Live and DR.Live.NpcName and DR.Live:NpcName(s.npc)
  return "buy it from " .. (type(name) == "string" and name or "its seller")
end
local NAME = { quest = "quest", dungeon = "dungeon", raid = "raid", vendor = "seller", reputation = "reputation", craft = "craft", ah = "auction", key = "key" }

local function stopOf(out)
  local r = out.reason
  return { why = PC.ReasonText(r), reason = r, waits = r.state == "waits" or nil }
end

-- Plan p goes way w from now on: its steps are w's. The lines of the entries already passed are of the old steps: dropped.
-- why: what made the way before (was) give way
local function take(p, w, was, why)
  local v, no = {}, p.goes and p.goes.no
  for k, x in pairs(p.v) do v[k] = x end
  v.steps = w.steps
  p.v, p.done = v, {}
  p.goes = { key = w.key, need = w.need, kind = w.kind, q = w.q, sec = w.sec, state = w.state, line = W.Words(w), no = no,
    changed = why and format("the %s way %s, going for: %s", NAME[was] or "listed", why, W.Words(w)) or nil }
  local R = Pool.On() and DingRushLog.lpOnly
  for _, e in ipairs(R and R.code.steps or NONE) do if type(e.lines) == "table" then e.lines[p.pid] = nil end end
end

-- What the window, the row and the chat say of plan p's way (PlanSay.lua): as it was when the plan took it
local function tell(P, p, w)
  P.way[p.pid], P.goalWay[p.pid] = w, { line = p.goes.line, changed = p.goes.changed, sec = p.goes.sec }
end

-- Before the pool is built: the plans of P whose code has an item goal and no steps of its own get those of their way, or
-- stop with why there is none. P.way[pid] = the way in use (D.Derive's), P.waySign[pid]: what Moved compares
function W.Fill(P)
  for _, p in ipairs(P.plans) do
    local has = #p.v.steps > 0
    if open(p.v) and (p.goes or not has) and not (has and p.goes.q and turnedIn(p.goes.q)) then -- (handed in: the item is on its way)
      local was = p.goes
      local out = W.Ask(p.v, was and was.no)
      local w = W.Choose(out, was and was.key, p.v.via)
      P.waySign[p.pid] = signOf(out)
      W.Mark(P, out)
      if not w then P.stops[p.pid] = stopOf(out)
      elseif was and was.key == w.key and has then
        was.sec, was.state, was.need = w.sec or was.sec, w.state, w.need
      else
        local old
        for _, x in ipairs(was and has and out.ways or NONE) do if x.key == was.key then old = x end end
        local why = nil
        if was and has then
          why = old and old.reason and format(old.state == "shut" and "is shut (%s)" or "has to wait (%s)", PC.ReasonText(old.reason))
            or old and old.sec and w.sec and format("takes %d min longer", floor((old.sec - w.sec) / 60 + 0.5)) or "is gone"
        end
        take(p, w, was and was.kind, why)
      end
      if w then tell(P, p, w) end
    end
  end
end

-- The quests whose refusal or shut way the pool should see end, when a giver offers one after all (Shut.Offered)
function W.Mark(P, out)
  for _, w in ipairs(out.ways) do
    local r = w.reason
    if w.state == "shut" and r.q then
      if r.why == "refused" then P.refused[r.q] = true elseif D.Way(r.q, P.own).state == "shut" then P.gone[r.q] = true end
    end
  end
end

-- The pool found that plans can't go on (Shut.Apply): one with an item goal tries its other ways. A listed code's own steps
-- were its way: only one that is open takes their place
function W.Stopped(P)
  for _, p in ipairs(P.plans) do
    local stop = P.stops[p.pid]
    if stop and not stop.looked and open(p.v) then
      local no = p.goes and p.goes.no or {}
      if p.goes then no[p.goes.key] = stop.reason or { why = "noway", state = "shut", text = stop.why } end
      local out = W.Ask(p.v, no)
      local w = W.Choose(out, nil, p.v.via)
      P.waySign[p.pid] = signOf(out)
      stop.looked = true -- (asked once for one stop: the next build of the same pool keeps the answer)
      if w and (p.goes or G.Class(w) == 1) then
        take(p, w, p.goes and p.goes.kind, format("is shut (%s)", stop.why))
        p.goes.no = next(no) and no or nil
        P.stops[p.pid] = nil
        tell(P, p, w)
      end
    end
  end
end

-- Did a way of a plan of pool P shut, open or begin to wait since the pool was built (Shut.Look)
function W.Moved(P)
  for _, p in ipairs(P.plans) do
    local was = P.waySign[p.pid]
    if was and open(p.v) and signOf(W.Ask(p.v, p.goes and p.goes.no)) ~= was then return true end
  end
  return false
end

-- A code read before Run (PC.Look): payload v with the steps of its way, and { way, ways, stop }; an own list, another goal: v
function W.Look(v)
  if #v.steps > 0 or not open(v) then return v, nil end
  local out = W.Ask(v)
  local w, full = W.Choose(out, nil, v.via), {}
  for _, x in ipairs(out.ways) do x.words = W.Words(x) end
  if not w then return v, { ways = out.ways, stop = stopOf(out) } end
  if not w.sec and w.state == "open" then w.sec = W.Price(w, herePt()) end
  for k, x in pairs(v) do full[k] = x end
  full.steps = w.steps
  return full, { way = w, ways = out.ways, line = W.Words(w) .. ((w.sec or 0) >= 30 and ", about " .. PC.Time.About(w.sec) or "") }
end
