-- DingRush: the moves registry: every mechanic the searches can use, what it needs, changes and costs, which layer
-- uses it and where it is built (new #86; docs/DESIGN-V6.md 5.6, 5.8). Search.Stage and PlanSearch read it; the
-- Router's held build (Replan.V6.Order) asks it for a line's move items and the node builders left (Moves.NodeOrder).
local _, DR = ...

local Moves = { list = {}, byId = {} }
DR.Moves = Moves

local floor, max, min = math.floor, math.max, math.min
local format, tostring, tonumber, type, pairs, ipairs = string.format, tostring, tonumber, type, pairs, ipairs

-- Switches (the keep rule of DESIGN-V6 section 10: a move ships on only when it lowers the hours to 60 in both worlds
-- on the reporting pairs, chained and marathon; tools/premise.py run --plan-k "moveFP=true" plays one on). With one
-- off, its node builder of Nodes.ORDER runs after the search instead (Moves.NodeOrder).
Moves.K_DEFAULT = {
  moveHearth = false,   -- the Hearthstone in the stage search (and Nodes.Hearth no longer placed after it)
  moveDeath = false,    -- death as travel in the stage search (and Nodes.Deathwarp no longer placed after it)
  moveBind = true,      -- the plan's stop's bind as an errand of the line (and Nodes.Bind no longer placed after it)
  moveInn = false,      -- a plan without stops (the route's stays): bind at the inn of the stay's map
  moveHearthExit = true, -- with moveHearth: the exit's leg may go through the Hearthstone ("Hearthstone ready" a need)
  moveArrive = false,   -- arrive ready: the next stop's level need as a miss cost of the line's catch-up
  moveBatch = false,    -- a stop opened for one errand that can wait for the next pass is left for that pass
  moveFP = true,        -- flight-point pickup: an unknown flight master of your side on a pass of the line
  -- new #88: the tools on the plan (Plan's section "tools": each priced by its payback, two re-times of the plan)
  toolMount = true,     -- riding at 40, or at the level its gold is in hand at
  toolFood = false,     -- XP food (+5 % kill XP) bought at an auction house and eaten for the kills
  toolAid = true,       -- First Aid: bandages in place of eating, for the classes that do not heal themselves
  toolBag = false,      -- #485: the Cozy Sleeping Bag's quest chain from level 14, then +3 % quest XP (off until the game confirms)
  toolPotion = false,   -- #554: a healing or mana potion in place of some rest (off until the gate judges it)
}
Moves.K = {}
for k, v in pairs(Moves.K_DEFAULT) do Moves.K[k] = v end
local K = Moves.K

-- Constants (seconds unless said)
Moves.C = {
  HEARTH_CD = 3600,     -- the cooldown (Classic's hour; Nav.hearthDur when the client has shown it)
  BIND_SEC = 20,        -- talk to the innkeeper
  BIND_YD = 60,         -- bound this close to the stop's inn: bound there
  BIND_PASS_YD = 300,   -- the bind is an errand of a pass through its town: a place of the line this close to the inn
  ARRIVE_LV = 0.25,     -- arrive ready: a stop's level need this close above the line's end is offered
  ARRIVE_MISS = 600,    -- ... and arriving under it costs this (the next trip to its trainer, ESTIMATE)
  BATCH_SEC = 1800,     -- a stop's errand that can wait: the next pass through a town comes within this many seconds
  FP_SEC = 15,          -- talk to the flight master
  FP_PASS_YD = 400,     -- a flight master this close to a place of the line (or you) is on a pass
  FP_V = 300,           -- what a flight point is worth to the rest of the plan (ESTIMATE: the later legs it flies)
  FP_N = 2,             -- at most this many a line
}
local C = Moves.C
-- HEARTH_SEC, HEARTH_PEN, DIE_SEC, WARP_PEN: one value, Nodes.K's (DR.Tunables "Nodes")
local NK = DR.Nodes.K

local HEARTHSTONE = 6948

-- Moves.Register{ id, layer ("stage", "plan", "stage,plan", "step"), built, switch (its Moves.K name, nil: always on), key,
-- needs, changes, cost (words: the Plan page and /dr moves), pre(st) (may it be used now), sec(st) (its seconds) }
function Moves.Register(m)
  if type(m) ~= "table" or type(m.id) ~= "string" then return nil end
  local old = Moves.byId[m.id]
  if old then
    for k, i in ipairs(Moves.list) do if i == old then Moves.list[k] = m end end
  else
    Moves.list[#Moves.list + 1] = m
  end
  Moves.byId[m.id] = m
  return m
end

function Moves.Get(id) return Moves.byId[id] end

-- The moves a layer uses ("stage" or "plan"), in the registry's order.
function Moves.Layer(layer)
  local out = {}
  for _, m in ipairs(Moves.list) do
    if type(m.layer) == "string" and m.layer:find(layer, 1, true) then out[#out + 1] = m end
  end
  return out
end

-- An advice key (s.mkey, "move:<id>...") refused: blocked for good with the NOW card's X, put off with Next for
-- DR.ADVICE_SKIP_SEC (new #106).
function Moves.Refused(key)
  if key == nil then return false end
  local f = DR.AdviceRefused
  return f and f("step:" .. tostring(key)) or false
end

-- A move is on: its switch (none: always) and, with a key, the key not refused.
function Moves.On(id, key)
  local m = Moves.byId[id]
  if not m then return false end
  if m.switch and not K[m.switch] then return false end
  if key ~= nil and Moves.Refused(key) then return false end
  return true
end

-- A Hardcore realm (Account.Ruleset): no death as travel there.
function Moves.Hardcore()
  local A = DR.Account
  if A and A.Ruleset then
    local ok, v = pcall(A.Ruleset)
    if ok then return v == "hardcore" end
  end
  return false
end

---------------------------------------------------------------------------------------------------- the world
local function have(item)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not f then return false end
  local ok, v = pcall(f, item)
  return ok and (tonumber(DR.Plain(v)) or 0) > 0
end

-- #1501: the cooldown for the plan being made: a full one when that plan starts with the Hearthstone.
function Moves.CdAfter(cd)
  if not (DR.Plan and DR.Plan.rt and DR.Plan.rt.hearthed) then return cd end
  return (DR.Nav and tonumber(DR.Nav.hearthDur)) or C.HEARTH_CD
end

-- The Hearthstone: {bind = {map, x, y, name} or nil (not bound anywhere known), cd = seconds until it is ready} or nil
-- (no stone, or the client does not say its cooldown).
function Moves.Hearth()
  local N = DR.Nav
  if not (N and N.HearthCooldown) or not have(HEARTHSTONE) then return nil end
  local cd = N.HearthCooldown()
  if cd == nil then return nil end
  cd = Moves.CdAfter(cd)
  local b = N.BindSpot and N:BindSpot()
  local bind = (type(b) == "table" and b.map and b.x and b.y) and { map = b.map, x = b.x, y = b.y, name = b.name } or nil
  return { bind = bind, cd = cd }
end

-- #164: the line leaves the Hearthstone out while Nav:HearthHold says it can wait (put off twice in this stay,
-- grouped with work near you, the current objective nearly done, a quest stop nearer than its saving).
function Moves.HearthHeld(a, h)
  local N = DR.Nav
  if not (N and N.HearthHold) then return false end
  local okC, cur = pcall(function() return N.Current and N:Current() end)
  local ok, why = pcall(N.HearthHold, N, okC and cur or nil, a.here, h and h.bind, a.places)
  return ok and why ~= nil or false
end

-- The spot of an NPC (an innkeeper of a stop): its spawn (NpcDB, the one on `map` first), else Live's inn table
-- (Live.INN_BY_BIND, with the bind name). -> {map, x, y}, the bind name or nil
local npcMemo = {}
function Moves.NpcAt(npc, map)
  npc = tonumber(npc)
  if not npc then return nil end
  local c = npcMemo[npc]
  if c ~= nil then
    if c then return c.at, c.name end
    return nil
  end
  local name, at
  local Lv = DR.Live
  for bind, e in pairs(Lv and Lv.INN_BY_BIND or {}) do
    if e.npc == npc then name = bind; at = { map = e.map, x = e.x, y = e.y } break end
  end
  local h = DR.Replan and DR.Replan.LiveHelp
  local spawns = h and h.qget and h.areaUi and h.qget("NpcDB", npc, "spawns")
  if type(spawns) == "table" then
    local best
    for area, pts in pairs(spawns) do
      local ui = h.areaUi(area)
      if ui and type(pts) == "table" and not (best and best.on) then
        for _, p in ipairs(pts) do
          local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
          if x and y and x >= 0 and y >= 0 then
            local on = ui == map
            if not best or (on and not best.on) then best = { map = ui, x = x, y = y, on = on } end
            if on then break end
          end
        end
      end
    end
    if best then at = { map = best.map, x = best.x, y = best.y } end
  end
  -- (a name is kept only when the table knew it: GetBindLocation's words)
  if name then name = name:gsub("^%l", string.upper):gsub(" %l", string.upper) end
  npcMemo[npc] = at and { at = at, name = name } or false
  return at, name
end
function Moves.Forget() npcMemo = {}; Moves.gyIdx = nil end

-- The inn of a map nearest p: Live's services index (its innkeepers), else its inn table (Live.INN_BY_BIND).
-- -> {npc, name (the bind's words, when known), map, x, y} or nil
function Moves.InnOn(map, p)
  local Lv = DR.Live
  if not (map and Lv) then return nil end
  local PD = DR.Nav and DR.Nav.PointDistance
  local best, bd
  local function try(e)
    local d = (p and PD) and PD(p, e) or 0
    if d and (not bd or d < bd) then best, bd = e, d end
  end
  local svc
  if Lv.NearestInn and p and p.x and p.y and p.map == map then
    local inn = Lv:NearestInn(map, p.x, p.y)
    if type(inn) == "table" then svc = { npc = inn.npc, name = nil, map = map, x = inn.x, y = inn.y } end
  end
  for bind, e in pairs(Lv.INN_BY_BIND or {}) do
    if e.map == map then
      local name = bind:gsub("^%l", string.upper):gsub(" %l", string.upper)
      if svc and svc.npc == e.npc then svc.name = name end
      if not svc then try({ npc = e.npc, name = name, map = e.map, x = e.x, y = e.y }) end
    end
  end
  return svc or best
end

-- The flight masters of your side whose taxi node you do not know, on a pass of the line: within FP_PASS_YD of where
-- you stand or of a place of the line (DR.TRAVEL_DATA.fms; DingRushDB.taxi, the nodes known), the nearest FP_N.
-- -> { {npc, map, x, y, name, d} }
function Moves.FlightPoints(here, places)
  local D, PD = DR.TRAVEL_DATA, DR.Nav and DR.Nav.PointDistance
  if not (type(D) == "table" and type(D.fms) == "table" and PD) then return {} end
  local side = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
  local t = type(DingRushDB) == "table" and DingRushDB.taxi or nil
  local mine = type(t) == "table" and DR.CharKey and t[DR.CharKey()] or nil
  mine = type(mine) == "table" and mine or {}
  local pts = { here }
  for _, q in ipairs(places or {}) do pts[#pts + 1] = q end
  local out = {}
  for _, f in ipairs(D.fms) do
    local name = f[6]
    local kn = type(name) == "string" and mine[name]
    if type(f[5]) == "string" and f[5]:find(side, 1, true) and not (type(kn) == "table" and (kn.state == 0 or kn.state == 1)) then
      local fm = { map = f[2], x = f[3], y = f[4] }
      local best
      for _, q in ipairs(pts) do
        if q and q.map == fm.map then
          local d = PD(q, fm)
          if d and (not best or d < best) then best = d end
        end
      end
      if best and best <= C.FP_PASS_YD then
        out[#out + 1] = { npc = f[1], map = fm.map, x = fm.x, y = fm.y, name = name, d = best }
      end
    end
  end
  table.sort(out, function(x, y) if x.d ~= y.d then return x.d < y.d end return x.npc < y.npc end)
  for k = #out, C.FP_N + 1, -1 do out[k] = nil end
  return out
end

-- The graveyard whose spirit healer you take when you die at p: the ones learned by play (Death), else the data
-- plugin's static table (Graveyards.lua: gy[id] = {map, uiMap, x, y, side, healer}) on the same map and your side.
-- -> {map, x, y} or nil
function Moves.Graveyard(p)
  if not (type(p) == "table" and p.map) then return nil end
  local D = DR.Death
  local g = D and D.NearestGraveyard and D:NearestGraveyard(p)
  if g then return g end
  local idx = Moves.gyIdx
  if idx == nil then
    idx = false
    local Dt = DR.Data
    local W = Dt and Dt.World and Dt.World("graveyards")
    if type(W) == "table" and type(W.gy) == "table" then
      local side = (UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "H" or "A"
      idx = {}
      for _, r in pairs(W.gy) do
        local ui, x, y, sd = type(r) == "table" and tonumber(r[2]), type(r) == "table" and tonumber(r[3]),
          type(r) == "table" and tonumber(r[4]), type(r) == "table" and r[5]
        if ui and x and y and (sd == nil or sd == "" or sd == side) then
          local l = idx[ui]
          if not l then l = {}; idx[ui] = l end
          l[#l + 1] = { map = ui, x = x, y = y }
        end
      end
    end
    Moves.gyIdx = idx
  end
  local list = idx and idx[p.map]
  if not list then return nil end
  local PD = DR.Nav and DR.Nav.PointDistance
  local best, bd
  for _, q in ipairs(list) do
    local d = PD and PD(p, q)
    if d and (not bd or d < bd) then best, bd = q, d end
  end
  return best
end

-- Death as travel's seconds at level L before a leg of `after` seconds from the graveyard: DIE_SEC (the walk to die),
-- the healer, the sickness the leg does not cover (Death.SickSec: none to 10, a minute a level 11 to 19, 10 minutes
-- from 20), the extra 25 % durability's repair at your time's value, WARP_PEN (buffs lost, the risk). -> sec, parts
function Moves.DeathSec(L, after)
  local D = DR.Death
  local sick = D and D.SickSec and D.SickSec(L) or 0
  local copper = D and D.RepairCopper and D.RepairCopper(L) or 0
  local pf = DR.Plan and DR.Plan.CopperPerSec -- (#262: the plan's price of gold with Plan.K.goldNodes, else 1 / mu)
  local cps = pf and pf(L, "nodes") or nil
  local repair = (cps and cps > 0) and copper / cps or 0
  local healer = D and D.K and D.K.HEALER_SEC or 6
  local sickCost = max(0, sick - max(0, tonumber(after) or 0))
  local sec = NK.DIE_SEC + healer + sickCost + repair + NK.WARP_PEN
  return sec, { sick = sick, sickCost = sickCost, copper = copper, repair = repair }
end

---------------------------------------------------------------------------------------------------- the plan's stops
-- The stops of the plan's stay i (an Atlas plan: the seq's stops before its first stage and between its stages):
-- { {town = innkeeper npc, todo = {...}, need = {...}, at = level} }
function Moves.Stops(p, i)
  local a = type(p) == "table" and type(p.atlas) == "table" and p.atlas.seq
  if type(a) ~= "table" or not i then return {} end
  local memo = p.rtStops
  if not (memo and memo.seq == a) then memo = { seq = a, by = {} }; p.rtStops = memo end
  local c = memo.by[i]
  if c then return c end
  local out, pend = {}, {}
  for _, e in ipairs(a) do
    if type(e) == "table" then
      if e.k == "stop" then pend[#pend + 1] = e
      elseif e.st then
        local st = tonumber(e.st)
        if st == i then for _, s in ipairs(pend) do out[#out + 1] = s end end
        pend = {}
        if st and st > i then break end
      end
    end
  end
  memo.by[i] = out
  return out
end

-- The next stop after stay i's stages (the stops before stay i + 1): its town and needs, or nil.
function Moves.NextStop(p, i)
  local list = Moves.Stops(p, (tonumber(i) or 0) + 1)
  return list[1]
end

local function hasTodo(s, what)
  for _, t in ipairs(type(s.todo) == "table" and s.todo or {}) do if t == what then return true end end
  return false
end
Moves.HasTodo = hasTodo

-- The move items of a held line (Replan.V6.Order): optional items, each taken only when its seconds pay, and the stop's errands.
-- a = {here, level, places, p, cur}. -> items, extra {bind, hearth, hearthExit, death = function(pos, L, after), bindWaits}
function Moves.StageItems(a)
  local items, extra = {}, {}
  local level = tonumber(a.level) or 1
  local h = (K.moveHearth or K.moveBind or K.moveInn) and Moves.Hearth() or nil
  extra.bind = h and h.bind or nil
  local PD = DR.Nav and DR.Nav.PointDistance
  local function bindItem(npc, at, name, line, note)
    local key = "move:bind:" .. tostring(npc)
    local d = (h.bind and PD) and PD(at, h.bind) or nil
    if (d and d <= C.BIND_YD) or Moves.Refused(key) then return end
    -- (no stop for one errand that can wait: the bind is done on a pass through its town, when one of the line's
    -- places, or where you stand, is within BIND_PASS_YD of the inn; else it waits for that pass)
    local near = false
    if PD then
      local d0 = a.here and PD(a.here, at)
      near = d0 ~= nil and d0 <= C.BIND_PASS_YD
      for _, q in ipairs(near and {} or a.places or {}) do
        local dq = PD(q, at)
        if dq and dq <= C.BIND_PASS_YD then near = true break end
      end
    end
    if not near then extra.bindWaits = name or npc return end
    local st = { type = "BIND", node = "bind", npc = npc, map = at.map, x = at.x, y = at.y, at = name,
      minutes = C.BIND_SEC / 60, mkey = key, move = "bind", line = line, note = note }
    items[#items + 1] = { s = st, pos = st, w = C.BIND_SEC, x = 0, move = "bind", bindTo = true }
  end
  if (K.moveBind or K.moveInn) and h and a.p and a.cur then
    local stay = a.p.stays and a.p.stays[a.cur]
    local stops = Moves.Stops(a.p, a.cur)
    if type(a.p.atlas) == "table" and a.p.atlas.seq then
      if not K.moveBind then stops = {} end
      -- the stop's bind (an Atlas plan names the inn of the stretch)
      for _, s in ipairs(stops) do
        if hasTodo(s, "bind") and s.town then
          local at, name = Moves.NpcAt(s.town, stay and stay.map)
          if at then
            bindItem(s.town, at, name, format("Bind at %s: the plan's Hearthstone comes back here",
              tostring(name or "the inn")), "the plan's stop for this stretch binds here")
          end
          break
        end
      end
    elseif K.moveInn and stay and a.here and a.here.map == stay.map and not (h.bind and h.bind.map == stay.map) then
      -- a plan without stops (the route's stays): the inn of the stay's map nearest you, when the Hearthstone lands
      -- off this map
      local inn = Moves.InnOn(stay.map, a.here)
      if inn then
        bindItem(inn.npc, inn, inn.name, format("Bind at %s: this stay plays around here", tostring(inn.name or "the inn")),
          "the Hearthstone lands off this zone")
      end
    end
  end
  -- flight-point pickup: worth FP_V (the later legs it lets fly), taken when its detour costs less
  if K.moveFP then
    for _, f in ipairs(Moves.FlightPoints(a.here, a.places)) do
      local key = "move:fp:" .. tostring(f.npc)
      if not Moves.Refused(key) then
        local st = { type = "GETFP", node = "fp", npc = f.npc, map = f.map, x = f.x, y = f.y, name = f.name, fp = f.name,
          minutes = C.FP_SEC / 60, mkey = key, move = "fp", v = C.FP_V,
          line = format("Flight point: %s", tostring(f.name)), note = "on the way: the later legs can fly from here" }
        items[#items + 1] = { s = st, pos = st, w = C.FP_SEC, x = 0, v = C.FP_V, opt = true, move = "fp" }
      end
    end
  end
  -- the Hearthstone lands at the line's bind (ctx.bind, or one the line makes on the way); its cooldown is state
  -- (it.after: seconds until ready, it.cd after a use), so a line that spends it early cannot use it at the exit, whose
  -- leg is the cheaper of the walk and HEARTH_SEC + HEARTH_PEN + the leg from the bind when it is ready there
  if K.moveHearth and h and not Moves.Refused("move:hearth") and not Moves.HearthHeld(a, h) then
    local st = { type = "HEARTH", node = "hearth", minutes = NK.HEARTH_SEC / 60, pen = NK.HEARTH_PEN, mkey = "move:hearth",
      move = "hearth" }
    items[#items + 1] = { s = st, w = NK.HEARTH_SEC, x = 0, pen = NK.HEARTH_PEN, opt = true, move = "hearth",
      after = h.cd > 0 and h.cd or nil, cd = (DR.Nav and tonumber(DR.Nav.hearthDur)) or C.HEARTH_CD }
    extra.hearth = true
    extra.hearthExit = K.moveHearthExit
  end
  -- death as travel: die, release and take the spirit healer of the place's graveyard; never on a Hardcore realm
  if K.moveDeath and not Moves.Hardcore() and not Moves.Refused("move:death") then
    local st = { type = "DEATHWARP", node = "deathwarp", deathwarp = true, mkey = "move:death", move = "death" }
    items[#items + 1] = { s = st, w = 0, x = 0, opt = true, move = "death" }
    extra.death = function(pos, L, after)
      local g = Moves.Graveyard(pos)
      if not g then return nil end
      return g, Moves.DeathSec(L or level, after)
    end
  end
  return items, extra
end

-- After the search: the move steps of the line get their places and words (the Hearthstone's landing, the graveyard,
-- the minutes), walking the line as the search did. seq: the line's items; ctx: the search's (from, bind, level);
-- extra: Moves.StageItems'. A move the line does not use is not in seq. -> nothing (the steps are filled in)
function Moves.Finish(seq, ctx, extra, travel)
  local pos, bind = ctx.from, extra and extra.bind
  local mapName = DR.Nav and DR.Nav.MapName
  local function where(p) return (p and mapName and mapName(p.map)) or "there" end
  for k, it in ipairs(seq) do
    local s = it.s
    if it.move == "hearth" and bind then
      s.tp = { map = bind.map, x = bind.x, y = bind.y }
      it.tp = s.tp
      s.to = bind.name or where(bind)
      s.line = format("Hearthstone to %s", tostring(s.to))
      s.note = s.note or "the line goes on from there: it saves the walk"
    elseif it.move == "death" and extra and extra.death and pos then
      local nx
      for j = k + 1, #seq do if seq[j].pos then nx = seq[j].pos break end end
      local g0 = Moves.Graveyard(pos)
      local after = (g0 and nx and travel) and travel(g0, nx) or 0
      local g, sec, parts = extra.death(pos, ctx.level, after)
      if g then
        s.tp = { map = g.map, x = g.x, y = g.y }
        it.tp = s.tp
        s.to = where(g)
        s.minutes = floor((sec - NK.WARP_PEN) / 6 + 0.5) / 10
        s.pen = NK.WARP_PEN
        it.w, it.pen = sec - NK.WARP_PEN, NK.WARP_PEN
        local bits = {}
        if (parts.sick or 0) > 0 then bits[#bits + 1] = "resurrection sickness " .. floor(parts.sick / 60 + 0.5) .. " min" end
        if (parts.copper or 0) > 0 and DR.Death and DR.Death.Money then
          bits[#bits + 1] = "repair " .. tostring(DR.Death.Money(parts.copper))
        end
        s.line = format("Deathwarp to %s", tostring(s.to))
        s.note = format("Die here on purpose and take the spirit healer (%s)%s", tostring(s.to),
          #bits > 0 and (": " .. table.concat(bits, ", ")) or "")
      end
    end
    if it.pos then pos = it.pos end
    if it.tp then pos = it.tp end
    if it.bindTo and it.pos then bind = { map = it.pos.map, x = it.pos.x, y = it.pos.y, name = s.at } end
  end
end

-- The node builders that still run after the search for a held line: Nodes.ORDER less the ones a move in the search
-- has taken over (with its switch on). stops: the plan has stops (an Atlas plan): its binds are the plan's.
function Moves.NodeOrder(order, held, stops)
  if not held then return order end
  local drop = { Hearth = K.moveHearth, Deathwarp = K.moveDeath, Bind = (K.moveBind and stops) or (K.moveInn and not stops) }
  local out = {}
  for _, n in ipairs(order or {}) do if not drop[n] then out[#out + 1] = n end end
  return out
end

-- "No stop is opened for one errand that could wait for the next pass". seq: a held line after Nodes:Place, walked as the scorer
-- walks it; stop: the plan's next stop at place `at`. An errand node (it.node "train" or "bind") that is a stop of its own
-- (none within FOLD_YD) and in the stop's todo waits for it when the line reaches it within BATCH_SEC. -> the line without those errands, the ones left ({it, why})
Moves.ERRAND_TODO = { train = "train", bind = "bind" }
function Moves.Batch(seq, ctx, stop, at)
  local left = {}
  if not (K.moveBatch and type(stop) == "table" and at and DR.Nodes and DR.Nodes.Walk) then return seq, left end
  local PD = DR.Nav and DR.Nav.PointDistance
  local Ps, TT, _, T = DR.Nodes.Walk(seq, ctx)
  local last = Ps[#seq + 1]
  local leg = (DR.Nodes.Travel and last) and DR.Nodes.Travel(last, at) or 0
  if (T or 0) + (leg or 0) > C.BATCH_SEC then return seq, left end
  local fold = (DR.Nodes.K and DR.Nodes.K.FOLD_YD) or 150
  local out = {}
  for k, it in ipairs(seq) do
    -- (new #125: a visit the due-now rule put in (it.mandatory) never waits: nothing does a stop's train errand)
    local todo = it.node and not it.mandatory and Moves.ERRAND_TODO[it.node]
    local alone = todo and hasTodo(stop, todo) and it.pos and PD
    if alone then
      for j, o in ipairs(seq) do
        if j ~= k and o.pos then
          local d = PD(o.pos, it.pos)
          if d and d <= fold then alone = false break end
        end
      end
    end
    if alone then
      left[#left + 1] = { it = it, why = format("%s waits for the plan's next stop (in ~%d min)", tostring(it.node),
        floor(((T or 0) - (TT[k] or 0) + (leg or 0)) / 60 + 0.5)) }
    else
      out[#out + 1] = it
    end
  end
  return out, left
end

---------------------------------------------------------------------------------------------------- the declared moves
-- DESIGN-V6 5.6's table: every mechanic and where it is built; the layers read the ones they price
local R = Moves.Register
R{ id = "run", layer = "stage,plan", built = "edge", needs = "the travel network (TravelNet)",
  changes = "your place", cost = "the leg: TravelNet.Seconds in the stage, the plan's edge on foot between stages" }
R{ id = "flight", layer = "stage,plan", built = "edge", needs = "the flight points known (the taxi map)",
  changes = "your place", cost = "the flight's measured time, else the prior (TravelNet); the plan's edge by flight" }
R{ id = "fp", layer = "stage,plan", built = "search", switch = "moveFP", key = "move:fp",
  needs = "a flight master of your side on a pass of the line, its node not known",
  changes = "the flight points known: the later legs can fly",
  cost = "FP_SEC and the detour, against FP_V (the later legs it flies, ESTIMATE); the plan search's flight edges" }
R{ id = "boat", layer = "stage,plan", built = "edge", needs = "the eight sea links (TravelNet, B1b's transports)",
  changes = "your place", cost = "the crossing and half the cycle as the wait (TravelNet's links)" }
R{ id = "hearth", layer = "stage,plan", built = "search", switch = "moveHearth", key = "move:hearth",
  needs = "a Hearthstone, a bind, the cooldown over", changes = "your place: the bind; the cooldown",
  cost = "HEARTH_SEC + HEARTH_PEN; in the plan search an edge to the bind (PlanSearch hearthSec, hearthCd)",
  pre = function(st) return st.hearthReady and st.bind end,
  eff = function(st) st.pos = st.bind; st.hearthReady = false; st.hearthAt = (st.t or 0) + C.HEARTH_CD end,
  sec = function() return NK.HEARTH_SEC + NK.HEARTH_PEN end }
R{ id = "bind", layer = "stage,plan", built = "search", switch = "moveBind", key = "move:bind",
  needs = "the plan's stop names the inn", changes = "where the Hearthstone lands",
  cost = "BIND_SEC at the innkeeper; in the plan search a stop of the stretch (PlanSearch binds)",
  sec = function() return C.BIND_SEC end }
R{ id = "inn", layer = "stage", built = "search", switch = "moveInn", key = "move:bind",
  needs = "a plan without stops; an inn on the stay's map (Live.lua's services, its inn table)",
  changes = "where the Hearthstone lands", cost = "BIND_SEC at the innkeeper, on a pass through its town" }
R{ id = "death", layer = "stage", built = "search", switch = "moveDeath", key = "move:death",
  needs = "a known graveyard (learned, or the data plugin's table); not Hardcore",
  changes = "your place: the graveyard of where you die; sickness, durability",
  cost = "DIE_SEC + the healer + the sickness the leg after does not cover + the repair at your time's value + WARP_PEN",
  pre = function(st) return st.graveyard and not st.hardcore end }
R{ id = "trick", layer = "stage", built = "edge", needs = "a zone trick checked in the game (data/tricks.json, #486)",
  changes = "your place; a warp: sickness, durability", cost = "its seconds + TRICK_K.PEN (TravelNet); a warp adds the "
    .. "death (DeathSec) and WARP_OFF with the deathwarp setting off; never on a Hardcore realm" }
R{ id = "classTravel", layer = "plan", built = "none",
  needs = "the class and race table (section 13)", changes = "the run speed from its level; teleports as edges",
  cost = "none: the speed is learned once seen (TravelNet); not priced in the searches yet" }
R{ id = "classQuests", layer = "plan", built = "plan", needs = "the class's chains",
  changes = "a stage option of the class", cost = "the Atlas's options (tools/atlas.py)" }
R{ id = "abandon", layer = "stage", built = "step", needs = "a quest the plan dropped, or one only taken to open another",
  changes = "a log slot", cost = "none: the log by value (Replan:LiveBuild's route.abandon)" }
R{ id = "bank", layer = "stage", built = "nodes", needs = "a mailbox or a bank on a stop",
  changes = "bag space; an item kept for a later hand-in", cost = "the detour and the postage (Nodes.Bags, Account.lua)" }
R{ id = "market", layer = "stage", built = "nodes", needs = "an AH price source; a capital on the way, else an alt that posts",
  changes = "gold for what the bags hold", cost = "the AH stop or the alt's mailbox and switch (Nodes.Market, Market.lua)" }
R{ id = "vendorWeapon", layer = "stage", built = "nodes", needs = "the gold, a vendor on the way",
  changes = "the weapon: kill time", cost = "the trip, the price at the price of gold (Nodes.Weapon)" }
R{ id = "bags", layer = "stage", built = "nodes", needs = "free slots", changes = "bag space",
  cost = "a full bag is a vendor trip (Nodes.Bags, Nodes.BagCost)" }
R{ id = "train", layer = "stage", built = "nodes", needs = "a level, the gold", changes = "the spells: kill time",
  cost = "the trip, the ranks' gold (Nodes.Train)" }
R{ id = "supply", layer = "stage", built = "nodes", needs = "a vendor", changes = "ammo, food, drink",
  cost = "a BUY stop where it costs least (Nodes.Supply)" }
R{ id = "grind", layer = "stage,plan", built = "nodes", needs = "a camp", changes = "XP",
  cost = "Model.Grind (Nodes.Grind; the plan's grinds and catch-up)" }
R{ id = "dungeon", layer = "stage,plan", built = "nodes", needs = "a group", changes = "XP, quests",
  cost = "Model.Dungeon (Nodes.Dungeon; the Atlas's dungeon variants)" }
-- new #88: the tools, investments priced by their payback (Plan.Tools: PlanSearch.Retime with and without them on the
-- plan's own numbers, less their seconds and their copper at the price of gold)
R{ id = "mount", layer = "plan", built = "plan", switch = "toolMount", key = "tool:mount",
  needs = "level 40 and the gold (Model.MountCost: 100 g, 90 at Honored, free for the class mounts)",
  changes = "every walked yard at +60 %", cost = "the trip (Model.TOOLS.MOUNT.trip); its copper is the wait for its gold: "
    .. "bought at the level the gold is in hand at (Model.MountLevel)" }
R{ id = "xpFood", layer = "plan", built = "plan", switch = "toolFood", key = "tool:food",
  needs = "level 15, an auction house on a pass (Boiled Clams)", changes = "+5 % kill XP for 15 minutes",
  cost = "10 s to eat one, its share of an auction-house visit, its copper at the price of gold (Model.FoodCost)" }
R{ id = "firstAid", layer = "plan", built = "plan", switch = "toolAid", key = "tool:aid",
  needs = "a First Aid trainer, cloth from the kills; a class whose rest is its health",
  changes = "bandages in place of eating (Model.RestF)",
  cost = "the trainer visits and the book once (Model.TOOLS.FIRST_AID.TRAIN, COPPER), 3 s a bandage made" }
R{ id = "bag", layer = "plan", built = "plan", switch = "toolBag", key = "tool:bag",
  needs = "level 14, the Cozy Sleeping Bag's chain (five zones) or the bag in your bags",
  changes = "+3 % quest XP for 2 h of play (Well-Rested; kill XP only if the game shows it)",
  cost = "the chain once (Model.TOOLS.BAG.chain), 3 min in the bag each 2 h it pays for (BAG.setup)" }
R{ id = "potion", layer = "plan", built = "plan", switch = "toolPotion", key = "tool:potion",
  needs = "a vendor or auction house on the plan's path, or a helper to buy and mail them",
  changes = "a potion each 2 min of fighting in place of that much eating or drinking (Model.PotionF)",
  cost = "the buy (POTION.buy s a stack) or the helper's errand, and the potion's copper" }

-- /dr moves: one line a move.
function Moves.Lines()
  local out = {}
  for _, m in ipairs(Moves.list) do
    local sw = m.switch and (K[m.switch] and " on" or " off") or ""
    out[#out + 1] = format("%s (%s, %s%s): %s", m.id, m.layer, m.built, sw, m.cost or "")
  end
  return out
end
