-- Train, part 2/2: due now, moving the step, the trainer window and its marks, live XP.
local _, DR = ...
local Train = DR.Train
local min, max, floor, tinsert = math.min, math.max, math.floor, table.insert
local format, tonumber, type, ipairs = string.format, tonumber, type, ipairs
-- #153: the earlier parts' locals (Train._)
local GAIN, LEAVE, cache, num = Train._.GAIN, Train._.LEAVE, Train._.cache, Train._.num
local call, nav, classInfo, book = Train._.call, Train._.nav, Train._.classInfo, Train._.book
local milestone, clock = Train._.milestone, Train._.clock
-- Train:DueNow is Decide's "go" without a step, so the TRAIN node, the town errand and the tile agree: wanted spells now, no
-- skip on record that still holds, not a few kills from a level with more, and gold for the cheapest. -> the want plan, or nil
-- and why ("nothing to read", "nothing to train", "declined", "skipped", "soon", "gold"). you stood by the trainer: Nav.CoreK.TRAINER_YARDS
function Train:DueNow(level, sec)
  local N = DR.Nav
  local lvl = N.MyLevel()
  level = num(level) or lvl
  local now = self:Count(level)
  if now == nil then return nil, "nothing to read" end
  if now <= 0 then return nil, "nothing to train" end
  -- (you closed the class trainer's window at this level with nothing bought: no forced visit, no town errand)
  local ts = type(DingRushLog) == "table" and DingRushLog.trainTownSkip
  if type(ts) == "table" and ts.key == DR.CharKey() and num(ts.level) == level then return nil, "declined" end
  local held = self:SkipHolds(level)
  if held and not Train.FreeVisit(held, num(sec), nil) then return nil, "skipped" end
  if level == lvl then
    local nextL = self:NextLevel(lvl)
    if nextL == lvl + 1 and Train.XPTo(nextL) <= Train.WaitK.SOON_FRAC * (num(N.MyXPMax()) or 0) then return nil, "soon" end
  end
  local plan = self:Plan(level)
  local money = num(call(GetMoney))
  if money and type(plan) == "table" and type(plan.train) == "table" then
    local cheapest
    for _, e in ipairs(plan.train) do
      local c = num(e.cost) or 0
      if not cheapest or c < cheapest then cheapest = c end
    end
    if cheapest and money < cheapest then return nil, "gold" end
  end
  return type(plan) == "table" and plan or { n = now }
end

-- #1436: every spell your sources list up to 60 that you lack, by name: { [name] = {levels} }; nil when none lists them.
-- The second return: the level the list reaches (a trainer's window ends where that trainer's teaching does).
local function rankLevels(self)
  local c = cache.ranks
  if c and clock() - c.t < Train._.CACHE_SEC then return c.by, c.top end
  local list, src = self:Services(60, true)
  local by, top = nil, 0
  for _, e in ipairs(list or {}) do
    by = by or {}
    if e.name and num(e.level) then by[e.name] = by[e.name] or {}; tinsert(by[e.name], num(e.level)) end
    top = max(top, num(e.level) or 0)
  end
  if src ~= "book" then top = 60 end
  cache.ranks = { t = clock(), by = by, top = top }
  return by, top
end

-- The level from which a spell learned at `level` has a newer rank to train; for a last rank where its source ends (60, or the
-- window's last level). nil when no source says.
function Train:NextRank(name, level)
  if not name then return nil end
  local by, top = rankLevels(self)
  local cls = classInfo()
  local sp = Train.POWER[cls] and Train.POWER[cls][name]
  local best = sp and 60 or by and by[name] and top or nil
  for _, list in ipairs({ sp and sp.levels or {}, by and by[name] or {} }) do
    for _, l in ipairs(list) do if l > level and l < best then best = l end end
  end
  return best
end

-- The first level past `level` at which the Atlas plan stops at a class trainer anyway; nil without one.
function Train.NextPlanStop(level)
  local MV, p = DR.Moves, DR.Plan and DR.Plan.Get and DR.Plan.Get()
  local cur = p and tonumber(p.cur)
  if not (cur and MV and MV.Stops and type(p.stays) == "table") then return nil end
  local best
  for i = cur, #p.stays do
    for _, s in ipairs(MV.Stops(p, i)) do
      local need = MV.HasTodo(s, "train") and type(s.need) == "table" and num(s.need.level)
      local at = need and max(need, floor(num(s.at) or 0)) -- (a stop due earlier is made where the plan gets to it)
      if at and at > level and (not best or at < best) then best = at end
    end
  end
  return best
end

-- #1436: the seconds new spells save: each its own gain (Nodes.SpellSpeed) on every level it serves: until its next rank
-- or the plan's next trainer stop, at most Nodes.K.TRAIN_LEVELS. A count, or a spell no source lists: one level.
function Train.Saving(spells, level)
  local Nd, sec = DR.Nodes, DR.Value.LevelSec
  local total = Nd.SpellSpeed(spells) * sec(level)
  local stop = min(60, level + Nd.K.TRAIN_LEVELS, Train.NextPlanStop(level) or 60)
  if type(spells) ~= "table" or stop <= level + 1 then return total end
  for L = level + 1, stop - 1 do
    local on = {}
    for _, e in ipairs(spells) do if (Train:NextRank(e.name, level) or 0) > L then on[#on + 1] = e end end
    if #on == 0 then break end
    total = total + Nd.SpellSpeed(on) * sec(L)
  end
  return total
end

-- A first visit: with no window read, no book and no Naowh, Count is nil and a fresh character would never go to read the
-- window. The plan's due train stop (Nodes.PlanTrainStop) is then the visit, once: DingRushLog.trainFresh ends it when you
-- stood by that trainer; the window's read ends them all. -> true when the visit is due.
local function freshDone()
  local r = DingRushLog.trainFresh
  if type(r) ~= "table" or r.key ~= DR.CharKey() then
    r = { key = DR.CharKey() }
    DingRushLog.trainFresh = r
  end
  r.done = type(r.done) == "table" and r.done or {}
  return r.done
end
function Train:FreshDue(stop, level, here)
  if type(stop) ~= "table" or not stop.npc or type(DingRushLog) ~= "table" then return false end
  if self:Count(level) ~= nil or book() then return false end
  local done = freshDone()
  local k = tostring(stop.npc) .. ":" .. tostring(stop.need)
  if done[k] then return false end
  local PD = DR.Nav and DR.Nav.PointDistance
  local d = (stop.at and here and PD) and PD(here, stop.at) or nil
  if d and d <= DR.Nav.CoreK.TRAINER_YARDS then
    done[k] = true
    return false
  end
  return true
end

-- #583: any class trainer's window serves the plan's due stop, read or not (the filter off, a list that never fills)
function Train:FreshServed(level)
  local Nd = type(DingRushLog) == "table" and DR.Nodes
  local st = Nd and Nd.PlanTrainStop and Nd.PlanTrainStop(num(level) or DR.Nav.MyLevel())
  if not (st and st.npc) then return false end
  freshDone()[tostring(st.npc) .. ":" .. tostring(st.need)] = true
  if DR.Gen then DR.Gen.Bump("skills") end
  return true
end

-- #473: the level a trainer must teach up to: the highest of the spells to buy at `level`, else `level`.
function Train.NeedLevel(level)
  level = num(level) or DR.Nav.MyLevel()
  local plan, top = Train:Plan(level), nil
  for _, e in ipairs(plan and plan.train or {}) do
    local lv = num(e.level)
    if lv and (not top or lv > top) then top = lv end
  end
  return top or level
end

-- #473: does npc sell spells of level `need`? Not past its list, nor after its window showed nothing at your level.
function Train.Teaches(npc, need)
  local none = DingRushLog and DingRushLog.trainNone
  if npc and type(none) == "table" and none.key == DR.CharKey() and none[npc] == DR.Nav.MyLevel() then return false end
  local cap = npc and Train.CAPS and Train.CAPS[npc]
  return not cap or cap >= (num(need) or Train.NeedLevel())
end

function Train.NothingAt(npc, level)
  if not (npc and DingRushLog) then return end
  local none = DingRushLog.trainNone
  if type(none) ~= "table" or none.key ~= DR.CharKey() then
    none = { key = DR.CharKey() }
    DingRushLog.trainNone = none
  end
  none[npc] = level
  if DR.Gen then DR.Gen.Bump("skills") end
end

-- Is n (an entry of Live's services index) a trainer of your class? (Nodes.ClassTrainer's test)
function Train.IsClassTrainer(n)
  if type(n) ~= "table" or type(n.trainer) ~= "string" then return false end
  local token, _, name = classInfo()
  local cls = type(token) == "string" and (token:sub(1, 1) .. token:sub(2):lower()) or name
  if type(cls) ~= "string" then return false end
  return n.trainer:lower():find((cls .. " Trainer"):lower(), 1, true) ~= nil and Train.Teaches(n.id)
end

-- The town errand of class training (Live:TickTownRun): spells due now (a fresh character: FreshDue on the plan's stop) -> a
-- group ahead of the profession errands: rank 3, NOW from TOWN_NOW_SEC of detour, never a far NPC (noFar). latch: kept
-- through a fight once shown, ended at the trainer's window; objective hold. nil when nothing is due or you closed the window at this level.
Train.TOWN_RANK, Train.TOWN_NOW_SEC = 3, 120
function Train:TownGroup(level, here)
  local ts = type(DingRushLog) == "table" and DingRushLog.trainTownSkip
  if type(ts) == "table" and ts.key == DR.CharKey() and num(ts.level) == (num(level) or DR.Nav.MyLevel()) then
    return nil -- (you closed its window at this level with nothing bought)
  end
  local plan = self:DueNow(level)
  local n = type(plan) == "table" and num(plan.n) or nil
  if not plan then
    local Nd = DR.Nodes
    local st = Nd and Nd.PlanTrainStop and Nd.PlanTrainStop(level)
    if not (st and self:FreshDue(st, level, here)) then return nil end
  end
  local what = (n and n > 0) and format("Train %d spell%s", n, n == 1 and "" or "s") or "Train your class spells"
  -- #323: the detail says what to buy (the want plan's spells, by name)
  local buy = {}
  for _, e in ipairs(type(plan) == "table" and type(plan.train) == "table" and plan.train or {}) do
    if e.name then buy[#buy + 1] = e end
  end
  -- #370: the NOW card's rows: each spell, and the first one's reason (the plan's best first)
  local items, top = {}, buy[1]
  for _, e in ipairs(buy) do items[#items + 1] = e.name .. (e.rank and (" r" .. e.rank) or "") end
  local why = not plan and "first visit: the trainer's list is not read yet"
    or (top and top.why and format("%s: %s", items[1], top.why)) or nil
  return { kind = "train:class", what = what, detail = Train._.names(buy), urgent = false, rank = Train.TOWN_RANK,
    nowSec = Train.TOWN_NOW_SEC, noFar = true, latch = true, match = Train.IsClassTrainer, items = items, whyNow = why }
end

---------------------------------------------------------------------------
-- Moving the step
---------------------------------------------------------------------------
local function stepGain(N, t, L)
  if t.type == "GRIND" and num(t.untilLevel) and t.untilLevel >= L then return math.huge end
  local x = num(t.xp)
  if x then return x end
  if t.type == "TURNIN" and t.q then
    local qi = N.route and type(N.route.quests) == "table" and N.route.quests[t.q]
    return type(qi) == "table" and num(qi.xp) or 0
  end
  return 0
end

-- The step after which the XP ahead reaches level d.level: index, or nil and "later" when a later
-- class TRAIN step comes first.
function Train:Cover(N, i, d)
  local s = N.steps[i]
  local need, acc = d.xp or 0, 0
  local last = min(#N.steps, i + (d.soon and Train.WaitK.SOON_STEPS or Train.WaitK.AHEAD))
  for k = i + 1, last do
    local t = N.steps[k]
    if self:IsClassStep(t) then return nil, "later" end
    if LEAVE[t.type] then return nil end
    if N.HasPos(t) and N.HasPos(s) then
      local dd = N.PointDistance(s, t)
      if not dd or dd > Train.WaitK.LEAVE_YD then return nil end
    end
    if GAIN[t.type] and not N:Satisfied(t, false, k) then
      acc = acc + stepGain(N, t, d.level)
      if acc >= need then return k end
    end
  end
  return nil
end

local saidKeys = {}
local function tell(text, key)
  local N = DR.Nav
  if N.AddTip then N:AddTip(text) end
  if key and not saidKeys[key] then
    saidKeys[key] = true
    DR.Print(text)
  end
end

-- Nav:StepChanged calls this before showing a step; true when the step moved. A wait moves the step behind the
-- quests and kills ahead that cover the XP left (same area, no flight or Hearthstone between); when nothing covers
-- it, the step stays and says why ("Train after level 8: about 300 XP to go"). A skip passes the step.
function Train:Guard(N)
  local n = nav()
  if self.inGuard or not (n and N.route) then return false end
  self.inGuard = true
  local moved = false
  local ok, err = pcall(function()
    for _ = 1, 6 do
      local i = n.step
      local s = N.steps[i]
      if not s or n.hold == i or (N.flags and N.flags.trained) then break end
      local d = self:Decide(s)
      if not d then s._wait = nil break end
      local lvl = N.MyLevel()
      local key = tostring(N.route.made) .. ":" .. tostring(s._idx) .. ":" .. lvl
      -- the step passes: nothing to train here now (a later visit, or the next one the planner makes)
      local function pass(text)
        s._wait = nil
        tell(text, "pass:" .. key)
        N.flags.trained = true
        return N:SkipSatisfied(false, "notrain")
      end
      local nothing = format("Class trainer: nothing to train at level %d", lvl)
      if d.kind == "skip" and d.skipped then -- new #59: you skipped it; back with new spells to train
        if not pass(format("Class trainer: skipped at level %d; %s", num(d.skipped.level) or lvl,
          d.next and format("next spells to train at level %d", d.next) or "back with new spells to train")) then break end
        moved = true
      elseif d.kind == "skip" then
        if not pass(nothing .. (d.next and format("; next at level %d", d.next) or "")) then break end
        moved = true
      else
        local text = Train.WaitTextD(d)
        n.trainWait = type(n.trainWait) == "table" and n.trainWait or {}
        local j, why = nil, nil
        if (n.trainWait[key] or 0) < Train.WaitK.MAX_WAITS then j, why = self:Cover(N, i, d) end
        if not j and d.soon then
          s._wait = nil -- something to train now: go now rather than wait without a plan
          break
        elseif not j and (why == "later" or d.xp > Train.WaitK.SOON_FRAC * N.MyXPMax()) then
          -- a later visit trains it, or the level is too far to wait for here
          if not pass(nothing .. (why == "later" and "; the next visit trains it"
            or format("; next at level %d", d.level))) then break end
          moved = true
        elseif not j then
          s._wait = text -- a few kills from the level: the trainer stays and says why
          tell(text, "wait:" .. key)
          break
        else
          n.trainWait[key] = (n.trainWait[key] or 0) + 1
          s._wait = text
          local view = {}
          for k = 1, i - 1 do view[#view + 1] = N.steps[k] end
          for k = i + 1, j do view[#view + 1] = N.steps[k] end
          view[#view + 1] = s
          for k = j + 1, #N.steps do view[#view + 1] = N.steps[k] end
          N:ApplyOrder(view, "train", 1)
          N:SkipSatisfied(false, "train")
          tell(text, "wait:" .. key)
          moved = true
        end
      end
    end
  end)
  self.inGuard = false
  if not ok then DR:Error("train guard", err) end
  return moved
end

-- Is the open trainer your class trainer? (not a profession or pet trainer)
local function classTrainer(npc)
  if IsTradeskillTrainer and call(IsTradeskillTrainer) == true then return false end
  local token, _, name = classInfo()
  local D = _G.NpcDB
  if npc and type(D) == "table" and type(D.Get) == "function" then
    local ok, sub = pcall(D.Get, npc, "subName")
    if ok and type(sub) == "string" and sub ~= "" then
      sub = sub:lower()
      local want = type(name) == "string" and name:lower() or (type(token) == "string" and token:lower()) or "?"
      return sub:find(want, 1, true) ~= nil and not sub:find("pet", 1, true)
    end
  end
  local N = DR.Nav
  local s = N and N.Current and N:Current()
  if s and s.npc and npc and s.npc == npc and Train:IsClassStep(s) then return true end
  return IsTradeskillTrainer ~= nil -- the client said it is no profession trainer
end

local function filterOn(f)
  if type(GetTrainerServiceTypeFilter) ~= "function" then return true end
  local v = call(GetTrainerServiceTypeFilter, f)
  return v == true or v == 1
end

-- #146: is npc a weapon master? (Nodes.MASTERS, else QuestieDB's subName)
local function weaponMaster(npc)
  local M = DR.Nodes and DR.Nodes.MASTERS
  if npc and type(M) == "table" and M[npc] then return true end
  local D = _G.NpcDB
  if npc and type(D) == "table" and type(D.Get) == "function" then
    local ok, sub = pcall(D.Get, npc, "subName")
    if ok and type(sub) == "string" and sub:lower():find("weapon master", 1, true) then return true end
  end
  return false
end

-- #1535: does this class trainer's window hide spells still to buy (its Available filter off)? An unread filter is no answer.
function Train.Hides(npc)
  if type(GetTrainerServiceTypeFilter) ~= "function" or weaponMaster(npc) or not classTrainer(npc) then return false end
  local ok, v = pcall(GetTrainerServiceTypeFilter, "available")
  if not ok then return false end
  if type(v) ~= "nil" then -- (older clients: nil is off)
    v = DR.Plain(v)
    if v ~= false and v ~= 0 then return false end
  end
  return (Train:Count(DR.Nav.MyLevel()) or 1) > 0
end

local function serviceCost(i)
  local f = GetTrainerServiceCost or (C_Trainer and C_Trainer.GetTrainerServiceCost)
  return type(f) == "function" and num(call(f, i)) or nil
end

local feeSaid = {}
-- the weapon skills' names (Nodes.WEAPON), loosely ("Bow", "two handed swords" -> the skill's name): only
-- those services are fees
local function loose(n) return (n:lower():gsub("[^%a]", ""):gsub("s$", "")) end
local function skillNames()
  local out = {}
  local W = DR.Nodes and DR.Nodes.WEAPON
  for _, w in pairs(type(W) == "table" and W or {}) do
    if type(w) == "table" and type(w[2]) == "string" then out[loose(w[2])] = w[2] end
  end
  return out
end
-- A weapon master's window: each weapon skill's fee (every skill listed, learned or not) -> DingRushDB.weaponFees
-- [skill] = copper (account-wide), .weaponFeeAny (the newest), and one "tc" record per skill and fee:
-- ("weapon", skill, cost, npc), which tools/budget_costs.py reads.
function Train.ReadWeaponWindow(npc)
  local names = skillNames()
  local total = num(call(GetNumTrainerServices)) or 0
  local db = DingRushDB
  if type(db) ~= "table" then return nil end
  local fees = type(db.weaponFees) == "table" and db.weaponFees or {}
  db.weaponFees = fees
  local n = 0
  for i = 1, min(total, 100) do
    local ok, name = pcall(GetTrainerServiceInfo, i)
    name = ok and DR.Plain(name) or nil
    name = type(name) == "string" and names[loose(name)] or nil
    local cost = serviceCost(i)
    if name and cost and cost > 0 then
      fees[name] = cost
      db.weaponFeeAny = cost
      n = n + 1
      local key = name .. ":" .. cost
      if not feeSaid[key] then
        feeSaid[key] = true
        if DR.Rec then DR:Rec("tc", "weapon", name, cost, npc) end
      end
    end
  end
  return n
end

-- Forever's fee for a weapon skill ("Bows") as read at a master's window, else any fee read there, else nil (the
-- weapon master node then prices Classic's 10s).
function Train.WeaponFee(skill)
  local db = DingRushDB
  if type(db) ~= "table" then return nil end
  local fees = type(db.weaponFees) == "table" and db.weaponFees or nil
  local v = fees and skill and num(fees[skill])
  return v or num(db.weaponFeeAny)
end

-- Service i of the open window: name, type word, rank text, in either GetTrainerServiceInfo order (#306, #323).
local function serviceInfo(i)
  local ok, a, b, c, d, e = pcall(GetTrainerServiceInfo, i)
  if not ok then return nil end
  return DR.U.trainerService(a, b, c, d, e)
end

-- The open window (a table per TRAINER_SHOW, nil when closed) and the one that gave a typed read (#323).
local openWin, typedWin
-- The class trainer's window -> DingRushLog.trainBook (and trainSeen). nil and "empty" when the list is not loaded
-- (TRAINER_SHOW comes before it fills: no row has a type), which never replaces the book (#323); after a typed read
-- of the same window an empty list is real: nothing left you can buy now.
function Train.ReadWindow()
  if type(GetNumTrainerServices) ~= "function" or type(GetTrainerServiceInfo) ~= "function" then return nil end
  local npc = DR.NpcID and DR.NpcID("npc")
  Train.classWindow = false
  if weaponMaster(npc) then Train.ReadWeaponWindow(npc) return nil end -- #146: no class trainer
  Train.classWindow = classTrainer(npc) -- new #65: the window's marks and right-click picks are for it alone
  if not Train.classWindow or not filterOn("available") then return nil end
  local total = num(call(GetNumTrainerServices)) or 0
  local lvl = DR.Nav.MyLevel()
  local avail, nextL, cost, typed = 0, nil, 0, 0
  local list = {} -- new #59: each service you lack, its name, rank, level and fee (the want list weighs them)
  for i = 1, min(total, 400) do
    local name, kind, sub = serviceInfo(i)
    if kind then typed = typed + 1 end
    local lv = type(GetTrainerServiceLevelReq) == "function" and num(call(GetTrainerServiceLevelReq, i)) or nil
    if kind == "available" then
      avail = avail + 1
      local c = serviceCost(i) or 0
      cost = cost + c
      list[#list + 1] = { name = type(name) == "string" and name or nil, rank = type(sub) == "string" and
        tonumber(sub:match("(%d+)")) or nil, level = lv or lvl, cost = c, kind = kind }
    elseif kind == "unavailable" then
      if lv and lv > lvl and (not nextL or lv < nextL) then nextL = lv end
      list[#list + 1] = { name = type(name) == "string" and name or nil, rank = type(sub) == "string" and
        tonumber(sub:match("(%d+)")) or nil, level = lv, cost = serviceCost(i) or 0, kind = kind }
    end
  end
  if typed == 0 and not (openWin and typedWin == openWin) then return nil, "empty" end -- #323: not loaded, or closed
  if typed > 0 then typedWin = openWin end
  -- #323: a read without the unavailable filter, or an empty one, keeps the book's ranks of later levels
  local unavail, old = filterOn("unavailable"), book()
  if (not unavail or typed == 0) and old and old.unavail then
    for _, e in ipairs(old.services) do
      local lv = num(e.level)
      if e.kind == "unavailable" and lv and lv > lvl then
        list[#list + 1] = e
        if not nextL or lv < nextL then nextL = lv end
      end
    end
    unavail = true
  end
  local rec = { level = lvl, avail = avail, next = nextL, t = time and time() or 0, npc = npc, cost = cost,
    services = list, unavail = unavail }
  if DingRushLog then DingRushLog.trainSeen, DingRushLog.trainBook = rec, rec end
  if avail == 0 then
    Train.NothingAt(npc, lvl)
  elseif npc and DingRushLog and type(DingRushLog.trainNone) == "table" then
    DingRushLog.trainNone[npc] = nil
  end
  if DR.Gen then DR.Gen.Bump("skills") end -- (new #125, #182: the town memo reads the book)
  for k in pairs(cache) do cache[k] = nil end
  return rec
end

local function clear() for k in pairs(cache) do cache[k] = nil end end
-- #323: the list fills about 1 s after TRAINER_SHOW: read again at +1 s and +3 s while that window is open and unread
local function readLater(win, again)
  if openWin ~= win then return end
  local _, why = Train.ReadWindow()
  if why == "empty" and again then
    C_Timer.After(2, DR.Safe("train window", function() readLater(win, false) end))
  elseif why == "empty" then -- #473: still no row 3 s on: this trainer has nothing for you
    Train.NothingAt(DR.NpcID and DR.NpcID("npc"), DR.Nav.MyLevel())
  end
end
DR:On("TRAINER_SHOW", DR.Safe("train window", function()
  local win = {}
  openWin = win
  local _, why = Train.ReadWindow()
  if why == "empty" and C_Timer then C_Timer.After(1, DR.Safe("train window", function() readLater(win, true) end)) end
end))
DR:On("TRAINER_CLOSED", function() openWin, typedWin = nil, nil end)
-- Money spent at the trainer: you trained, the skip on record is done with. The class trainer's window closed with nothing
-- spent: you said no for this level, and the town errand stops pointing at it until the next level (DingRushLog.trainTownSkip
-- = {key, level, t}); the route's TRAIN step keeps its own skip (Nav:Go "skip", RememberSkip)
local moneyAt, classAt
DR:On("TRAINER_SHOW", function()
  moneyAt, classAt = num(call(GetMoney)), Train.classWindow
  if Train.classWindow then Train:FreshServed() end
  -- (new #128's latch of the town's class errand ends at the trainer's window: served)
  local L = DR.Live
  if Train.classWindow and L and type(L.townLatch) == "table" then L.townLatch["train:class"] = nil end
end)
DR:On("TRAINER_CLOSED", function()
  local m0, m1 = moneyAt, num(call(GetMoney))
  local wasClass = classAt
  moneyAt, classAt = nil, nil
  if m0 and m1 and m1 < m0 and DingRushLog then DingRushLog.trainSkip = nil end
  if wasClass and m0 and m1 and m1 >= m0 and type(DingRushLog) == "table" then
    DingRushLog.trainTownSkip = { key = DR.CharKey(), level = DR.Nav.MyLevel(), t = time and time() or 0 }
    if DR.Gen then DR.Gen.Bump("skills") end -- (#182: the town memo is worked out again)
  end
end)
DR:On("TRAINER_UPDATE", DR.Safe("train window", Train.ReadWindow))

-- The class trainer window: a service the want list skips is marked "skip" on its row; hovering says DingRush's pick and why;
-- right-click flips it (Train.SetPick). The rows are the frame's own buttons (Blizzard_TrainerUI or a ScrollBox's frames);
-- hooks only, nothing of the frame is replaced.
local W = { hooked = setmetatable({}, { __mode = "k" }), tags = setmetatable({}, { __mode = "k" }), MAX = 40 }
Train.Window = W

-- The service index of a trainer row button, nil for none.
function W.Index(b)
  if type(b) ~= "table" then return nil end
  local d = type(b.GetElementData) == "function" and call(b.GetElementData, b) or nil
  local i = num(b.skillIndex) or num(b.index) or (type(d) == "table" and (num(d.skillIndex) or num(d.index))) or nil
  if not i and type(b.GetID) == "function" then i = num(call(b.GetID, b)) end
  return i and i > 0 and i or nil
end

-- Service i of the open window weighed: e ({name, rank, level, cost}), tier, why, your pick; nil for a header,
-- a spell you know or a window that isn't your class trainer.
function W.Weigh(i)
  if not (Train.classWindow and i and type(GetTrainerServiceInfo) == "function") then return nil end
  local name, kind, sub = serviceInfo(i)
  if type(name) ~= "string" or (kind ~= "available" and kind ~= "unavailable") then return nil end
  local lv = type(GetTrainerServiceLevelReq) == "function" and num(call(GetTrainerServiceLevelReq, i)) or nil
  local e = { name = name, rank = type(sub) == "string" and tonumber(sub:match("(%d+)")) or nil,
    level = lv or DR.Nav.MyLevel(), cost = serviceCost(i) or 0 }
  if milestone(e) then return nil end
  local cls = classInfo()
  local spec = Train.WantSpec()
  local tier, _, why = Train.Want(e, cls, spec, Train.Role(cls, spec))
  return e, tier, why, Train.Pick(name)
end

-- The mark on a row: "skip" for the want list's skips, "skip (you)" / "train (you)" for your picks, "" otherwise.
function W.Mark(tier, pick)
  if pick == "skip" then return "|cffe0a0ffskip (you)|r" end
  if pick == "train" then return "|cffe0a0fftrain (you)|r" end
  if tier == "skip" then return "|cff9d9d9dskip|r" end
  return ""
end

local function buttons()
  local out = {}
  for k = 1, W.MAX do
    local b = _G["ClassTrainerSkill" .. k]
    if not b then break end
    out[#out + 1] = b
  end
  local f = _G.ClassTrainerFrame
  local sb = type(f) == "table" and f.ScrollBox or nil
  if type(sb) == "table" and type(sb.GetFrames) == "function" then
    local ok, list = pcall(sb.GetFrames, sb)
    for _, b in ipairs(ok and type(list) == "table" and list or {}) do out[#out + 1] = b end
  end
  return out
end

function W.Paint(b)
  local tag = W.tags[b]
  if not tag then
    if type(b.CreateFontString) ~= "function" then return end
    tag = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    if not tag then return end
    if tag.SetPoint then tag:SetPoint("RIGHT", b, "RIGHT", -4, 0) end
    W.tags[b] = tag
  end
  local e, tier, _, pick = W.Weigh(W.Index(b))
  tag:SetText(e and W.Mark(tier, pick) or "")
end

function W.PaintAll()
  for _, b in ipairs(buttons()) do
    if Train.classWindow then
      W.Hook(b)
      W.Paint(b)
    elseif W.tags[b] then
      W.tags[b]:SetText("")
    end
  end
end

-- What hovering row b says (GameTooltip lines), nil for a row with no spell to weigh.
function W.Tip(b)
  local e, tier, why, pick = W.Weigh(W.Index(b))
  if not e then return nil end
  local head = pick and format("DingRush: %s (your pick)", pick)
    or format("DingRush: %s", tier == "skip" and "skip" or (tier == "high" and "train first" or "train"))
  local lines = { head }
  if why and why ~= "" then lines[#lines + 1] = why end
  lines[#lines + 1] = pick and "Right-click: back to DingRush's pick"
    or format("Right-click: mark %s %s (every rank)", e.name, tier == "skip" and "train" or "skip")
  return lines
end

-- Right-click on row b: your pick, as W.Tip says. Returns the new pick (nil: back to the want list).
function W.Toggle(b)
  local e, tier, _, pick = W.Weigh(W.Index(b))
  if not e then return nil end
  local v
  if not pick then v = tier == "skip" and "train" or "skip" end
  Train.SetPick(e.name, v)
  DR.Print(v and format("Trainer: %s marked %s (every rank); right-click again for DingRush's pick", e.name, v)
    or format("Trainer: %s back to DingRush's pick", e.name))
  W.PaintAll()
  return v
end

-- fresh: a new tooltip (after a right-click); else our lines go under the frame's own when it shows one for b
local function showTip(b, fresh)
  local lines = W.Tip(b)
  local GT = _G.GameTooltip
  if not (lines and type(GT) == "table") then return end
  if fresh or not (GT.GetOwner and GT:GetOwner() == b and GT.IsShown and GT:IsShown()) then
    GT:SetOwner(b, "ANCHOR_RIGHT")
  end
  for k, l in ipairs(lines) do
    if k == 1 then GT:AddLine(l, 0.88, 0.63, 1) else GT:AddLine(l, 0.8, 0.8, 0.8, true) end
  end
  GT:Show()
end

function W.Hook(b)
  if type(b) ~= "table" or W.hooked[b] or type(b.HookScript) ~= "function" then return end
  W.hooked[b] = true
  b:HookScript("OnEnter", DR.Safe("train window tip", function(self) showTip(self) end))
  b:HookScript("OnLeave", function(self)
    local GT = _G.GameTooltip
    if type(GT) == "table" and GT.GetOwner and GT:GetOwner() == self then GT:Hide() end
  end)
  -- OnMouseUp: the row's own OnClick (the left button) stays the frame's; the right button is ours
  b:HookScript("OnMouseUp", DR.Safe("train window pick", function(self, button)
    if button ~= "RightButton" then return end
    W.Toggle(self)
    if self.IsMouseOver and self:IsMouseOver() then showTip(self, true) end
  end))
end

-- The frame's update hook, once (the frame is load-on-demand: tried at its ADDON_LOADED and every window), then
-- the rows painted.
function W.Setup()
  if not W.updHooked and type(hooksecurefunc) == "function" then
    if type(_G.ClassTrainerFrame_Update) == "function" then
      hooksecurefunc("ClassTrainerFrame_Update", DR.Safe("train window paint", W.PaintAll))
      W.updHooked = true
    else
      local f = _G.ClassTrainerFrame
      local sb = type(f) == "table" and f.ScrollBox or nil
      if type(sb) == "table" and type(sb.Update) == "function" then
        hooksecurefunc(sb, "Update", DR.Safe("train window paint", W.PaintAll))
        W.updHooked = true
      end
    end
  end
  W.PaintAll()
end

DR:On("ADDON_LOADED", function(_, name) if name == "Blizzard_TrainerUI" then pcall(W.Setup) end end)
local function later()
  if C_Timer and C_Timer.After then C_Timer.After(0, DR.Safe("train window", W.Setup)) else pcall(W.Setup) end
end
DR:On("TRAINER_SHOW", later)
DR:On("TRAINER_UPDATE", later)
DR:On("TRAINER_CLOSED", function() Train.classWindow = false end)
DR:On("LEARNED_SPELL_IN_TAB", clear)
DR:On("SPELLS_CHANGED", clear)

-- Live XP: a waiting step's text follows the XP; at the level-up it is looked at again.
local function waitUpdate()
  local N = DR.Nav
  local s = N and N.Current and N:Current()
  if not (s and s._wait) then return end
  local d = Train:Decide(s)
  s._wait = d and d.kind == "wait" and Train.WaitTextD(d) or nil
  if DR.UI and DR.UI.Refresh then DR.UI:Refresh() end
end
DR:On("PLAYER_XP_UPDATE", DR.Safe("train xp", waitUpdate))
DR:On("PLAYER_MONEY", DR.Safe("train money", waitUpdate))
DR:On("PLAYER_LEVEL_UP", DR.Safe("train level", function()
  clear()
  local N = DR.Nav
  local s = N and N.Current and N:Current()
  if not (s and Train:IsClassStep(s)) then return end
  C_Timer.After(1, DR.Safe("train level", function()
    clear()
    local cur = N:Current()
    if cur ~= s then return end
    if N.StepChanged then N:StepChanged() end
  end))
end))
