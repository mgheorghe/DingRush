-- Gear part 2/3: candidates, variants and the goals.
local _, DR = ...
local Gear = DR.Gear
local floor, ceil, min, max, huge, sqrt, abs = math.floor, math.ceil, math.min, math.max, math.huge, math.sqrt, math.abs
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort, tconcat = table.sort, table.concat
local CACHE_SEC, K, SLOT_INV, SLOT_LABEL = Gear._.CACHE_SEC, Gear._.K, Gear._.SLOT_INV, Gear._.SLOT_LABEL
local LINE, STAT_ORDER, N = Gear._.LINE, Gear._.STAT_ORDER, DR.Names
local STAT_NOTE, FAVOR_VENDOR, num = Gear._.STAT_NOTE, Gear._.FAVOR_VENDOR, Gear._.num
local GQ, NF, side, faction, myLevel = Gear._.GQ, Gear._.NF, Gear._.side, Gear._.faction, Gear._.myLevel
local itemName, count, professions = Gear._.itemName, Gear._.count, Gear._.professions
local planCost = Gear._.planCost

---------------------------------------------------------------------------
-- Candidates: how each ranked item can be reached
---------------------------------------------------------------------------
local productIdx = {} -- line -> {product item -> Naowh entry} (false: none)
local function naowhEntry(prof, item)
  local line = LINE[prof]
  if not line then return nil end
  local idx = productIdx[line]
  if idx == nil then
    local ns = NF()
    local d = ns and type(ns.RecipeData) == "table" and ns.RecipeData[line]
    if not (type(d) == "table" and type(d.recipes) == "table") then return nil end -- Naowh may load later
    idx = {}
    for _, e in ipairs(d.recipes) do if type(e) == "table" and e.item then idx[e.item] = e end end
    productIdx[line] = idx
  end
  return idx and idx[item] or nil
end
function Gear.Reset() productIdx = {}; Gear.cache = nil; Gear.repT = nil; Gear.index = nil; Gear.loadTried = nil; Gear.lastGoals = nil; Gear.gen = Gear.gen + 1 end

-- The learned recipe that makes item (from Craft's scan): recipe ID, reagents.
local function learnedRecipe(prof, item, name)
  local book = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes[prof]
  if type(book) ~= "table" or type(book.recipes) ~= "table" then return nil end
  for id, r in pairs(book.recipes) do
    if type(r) == "table" and r.learned ~= false and (r.product == item or (name and r.name == name)) then return id, r end
  end
  return nil
end

-- A crafted item's plan: {item, name, spell, vendors = {{npc, name, map, x, y, favor}}, drop, trainer, vendorText}
local function planFor(prof, item, f)
  local e = naowhEntry(prof, item)
  local G = GQ()
  local cr = G and type(G.CraftRecipes) == "table" and G.CraftRecipes[item]
  local plan = { item = e and num(e.recipe) or (type(cr) == "table" and num(cr[1])) or nil, vendors = {}, spell = e and num(e.spell) }
  plan.name = (plan.item and itemName(plan.item)) or (type(cr) == "table" and cr[2]) or nil
  if e then
    if e.source == "trainer" then plan.trainer = true end
    for _, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do
      local fv = FAVOR_VENDOR[num(v[1]) or 0]
      local tag = fv and fv[1] or v[3]
      if type(tag) ~= "string" or tag == "" or tag == "-" or tag:find(side(), 1, true) then
        plan.vendors[#plan.vendors + 1] = { npc = num(v[1]), name = v[2], map = num(v[4]), x = num(v[5]), y = num(v[6]),
          favor = fv ~= nil }
      end
    end
    if e.source == "drop" or e.drops or e.bosses or e.world then plan.drop = true end
  else
    -- no Naowh: GearQuest's text names the camp vendors ("buy the recipe from Gor'mak ... or from Stondry Darkhammer")
    local ins = type(f.instructions) == "string" and f.instructions or ""
    for npc, fv in pairs(FAVOR_VENDOR) do
      if fv[1] == side() and ins:find(fv[2], 1, true) then
        plan.vendors[#plan.vendors + 1] = { npc = npc, name = fv[2], map = fv[3], x = fv[4], y = fv[5], favor = true }
      end
    end
    if not plan.vendors[1] and ins:find("buy the recipe", 1, true) then plan.vendorText = true end
    if ins:find("pattern drops", 1, true) or ins:find("drops from", 1, true) then plan.drop = true end
  end
  return plan
end

local function reqSkill(prof, item, f)
  local e = naowhEntry(prof, item)
  if e and num(e.skill) then return num(e.skill) end
  local s = type(f.instructions) == "string" and f.instructions:match("requires skill (%d+)")
  return tonumber(s)
end

-- When the route reaches the first step matching pred: Craft.RouteStop's table, or nil.
local function routeStop(pred)
  local C = DR.Craft
  if not (C and C.RouteStop) then return nil end
  local ok, info = pcall(C.RouteStop, pred)
  return ok and type(info) == "table" and info or nil
end
local function when(info)
  local C = DR.Craft
  if not (info and C and C.When) then return nil end
  local ok, s = pcall(C.When, info, myLevel())
  return ok and s or nil
end

-- #115 item 19: GearQuest's reqRep ({{"The League of Arathor", "Friendly"}}) against your standings. A faction not
-- in your list (or under a folded header) counts as not met: no advice beats a wrong buy.
local STANDING = { Hated = 1, Hostile = 2, Unfriendly = 3, Neutral = 4, Friendly = 5, Honored = 6, Revered = 7, Exalted = 8 }
local function repMet(req)
  if type(req) ~= "table" or not req[1] then return true end
  local now = GetTime and GetTime() or 0
  local repCache = Gear.repCache
  if not (repCache and Gear.repT and now - Gear.repT <= CACHE_SEC) then
    repCache, Gear.repT = {}, now
    Gear.repCache = repCache
    for _, r in ipairs(DR.RepRows and DR.RepRows() or {}) do -- #841: either faction API
      if type(r.name) == "string" then repCache[r.name] = r.standing end
    end
  end
  for _, r in ipairs(req) do
    local need = type(r) == "table" and STANDING[r[2]]
    if need and (repCache[r[1]] or 0) < need then return false end
  end
  return true
end
Gear.RepMet = repMet

-- One candidate: {item, rank, score, name, f, how, reach (lower is easier), ...}, or nil if out of reach.
local function reach(c, f, profs, favor)
  if not repMet(f.reqRep) then return nil end
  local st = f.sourceType
  c.name = f.name or itemName(c.item) or ("item " .. c.item)
  if st == "profession" then
    local prof = f.profession
    local mine = prof and profs[prof]
    if not mine or mine.max <= 0 then return nil end
    c.how, c.prof, c.have = "craft", prof, mine.rank
    c.skill = reqSkill(prof, c.item, f) or 0
    c.recipe = learnedRecipe(prof, c.item, f.name)
    c.known = c.recipe ~= nil
    c.plan = planFor(prof, c.item, f)
    c.planHeld = c.plan.item and count(c.plan.item, true) > 0 or false
    local gap = max(0, c.skill - mine.rank)
    if gap > K.SKILL_WINDOW then
      c.later = format("%s %d%s", prof, c.skill, (not c.known and c.plan.drop) and ", plan drops in dungeons" or "")
      return nil
    end
    if not c.known and not c.planHeld then
      local v = c.plan.vendors[1]
      if v then
        c.plan.vendor = v
        if v.favor and c.plan.item then
          c.plan.cost = planCost(c.plan.item)
          local need = c.plan.cost and c.plan.cost.amount
          c.reachCost = (need and favor and favor < need) and 1 or 0
        end
      elseif not c.plan.trainer and not c.plan.vendorText then
        c.later = c.plan.drop and "plan drops" or "plan source unknown"
        return nil
      end
    end
    c.reach = (c.reachCost or 0) + gap / 15
    return c
  elseif st == "vendor" then
    -- "Bought from Dorin Songblade in Stormwind (Alliance) or Sana in Orgrimmar (Horde)."
    local body = type(f.instructions) == "string" and f.instructions:match("^Bought from (.-)%.?$")
    local any, mine
    for part in ((body or "") .. " or "):gmatch("(.-) or ") do
      local who, where, fac = part:match("^(.-) in (.-) %((%a+)%)$")
      if not who then who, where = part:match("^(.-) in (.+)$") end
      if who then
        any = true
        if not fac or fac == faction() then mine = mine or { who, where } end
      end
    end
    if any and not mine then return nil end -- only the other faction sells it
    c.how, c.reach = "vendor", 1
    c.npc, c.where = mine and mine[1] or f.npc, mine and mine[2] or f.zone
    return c
  elseif st == "quest_reward" and f.questName then
    local stop = routeStop(function(s) return s.type == "TURNIN" and s.name == f.questName end)
    if not stop then return nil end
    c.how, c.reach, c.quest, c.when = "quest", 1, f.questName, when(stop)
    return c
  elseif (st == "boss_drop" or st == "raid_trash") and f.zone then
    local stop = routeStop(function(s) return s.type == "DUNGEON" and s.name == f.zone end)
    if not stop then return nil end
    c.how, c.reach, c.zone, c.when = "dungeon", 2, f.zone, when(stop)
    return c
  end
  return nil
end

---------------------------------------------------------------------------
-- Variants: why one beats the other ("+11 spell power for threat" vs "+7 defense")
---------------------------------------------------------------------------
local function stats(item)
  local G = GQ()
  local s = G and type(G.Data.itemStats) == "table" and G.Data.itemStats[item]
  local out = {}
  if type(s) == "table" then
    for k, v in pairs(s) do out[N.GQ[k] or k] = v end
    return out
  end
  for k, v in pairs(DR.ItemStats("item:" .. item) or {}) do -- points only: the chances are fractions of a percent
    if N.API[k] and not N.RATING[k] and num(v) then out[N.API[k]] = num(v) end
  end
  return out
end

-- #146: a weapon's DPS, a link or an item ID: a link's own stats first (its random suffix), then GearQuest's
-- itemStats (dps, every item its class data lists), then the item's stats by ID (only once the client has it).
function Gear.ItemDPS(item)
  local link = type(item) == "string" and item or nil
  local id = type(item) == "number" and item or (link and tonumber(link:match("item:(%d+)"))) or nil
  local function own(arg)
    local t = DR.ItemStats(arg)
    local v = t and num(t.ITEM_MOD_DAMAGE_PER_SECOND_SHORT)
    return v and v > 0 and v or nil
  end
  local v = link and own(link)
  if v then return v end
  local G = GQ()
  local s = G and id and type(G.Data.itemStats) == "table" and G.Data.itemStats[id]
  v = type(s) == "table" and num(s.dps) or nil
  if v and v > 0 then return v end
  return id and own("item:" .. id) or nil
end

-- The stats a has more of than b: "+11 spell power for threat".
local function edge(a, b, class, spec)
  local sa, sb = stats(a), stats(b)
  local notes = STAT_NOTE[class] and STAT_NOTE[class][spec] or {}
  local parts = {}
  for _, k in ipairs(STAT_ORDER) do
    local va, vb = num(sa[k]) or 0, num(sb[k]) or 0
    if va > vb and #parts < 2 and not (k == "healing" and (num(sa.sp) or 0) > (num(sb.sp) or 0)) then
      parts[#parts + 1] = format("+%d %s%s", va, N.WORD[k] or k, notes[k] and (" for " .. notes[k]) or "")
    end
  end
  return tconcat(parts, ", ")
end

-- "Crusader's" from "Crusader's Silvered Chain Helm" against "Protector's Silvered Chain Helm"
local function short(a, b)
  local wa, wb = {}, {}
  for w in a:gmatch("%S+") do wa[#wa + 1] = w end
  for w in b:gmatch("%S+") do wb[#wb + 1] = w end
  local k = 0
  while k < #wa - 1 and k < #wb - 1 and wa[#wa - k] == wb[#wb - k] do k = k + 1 end
  if k == 0 then return a end
  return tconcat(wa, " ", 1, #wa - k)
end

-- Goals: the equipped item of a slot name: {inv, item, name, rank, score} (weakest of two slots), or false (empty).
local function equipped(slotName, ranked)
  local weakest
  for _, inv in ipairs(SLOT_INV[slotName] or {}) do
    local id = DR.WornId(inv)
    if not id then return { inv = inv, empty = true } end
    local r = ranked[id]
    local e = { inv = inv, item = id, rank = r and r.rank, score = r and r.score }
    local w = e.rank and e.score or -1
    if not weakest or w < (weakest.rank and weakest.score or -1) then weakest = e end
  end
  return weakest
end

local function twoHanded()
  local id = GetInventoryItemID and num(GetInventoryItemID("player", 16))
  if not (id and C_Item and C_Item.GetItemInfoInstant) then return false end
  local ok, _, _, _, loc = pcall(C_Item.GetItemInfoInstant, id)
  return ok and loc == "INVTYPE_2HWEAPON"
end

-- #1020: the build in the goals' job pauses between slots (slotPause: its own coroutine yields once the job's slice is spent)
local slicing
local function slotPause()
  if not (slicing and coroutine.running() == slicing) then return end
  local J = DR.Craft.JOBS
  local j, t = J.cur, debugprofilestop and debugprofilestop()
  if j and j.t0 and t and t - j.t0 >= J.MS then coroutine.yield() end
end
-- a sliced build whose job was dropped half made (Craft.JOBS.Clear) is closed, or every later call would get the last goals
local function dropped(self)
  local o = self.goalsOwner
  local j = o and DR.Craft.JOBS.byKey["gear goals"]
  if not o or (j and j.co == o) then return end
  self.goalsOwner, self.goalsDepth, self.goalsSlice, slicing = nil, 0, nil, nil
end

-- goal = {slot, label, eq = {item, rank, empty}, pick = candidate, alt = candidate (same source,
-- the next variant), later = {name, rank, why} (a better item still out of reach)}
local function goalsNow()
  -- #390: our own source rows, when a plugin turned them on. GearQuest is not read on this path.
  local S = DR.GearSrc
  if S and S.Active and S.Active() then return S.Goals() end
  local idx = Gear:Index()
  if not idx then return {} end
  local level, profs = myLevel(), professions()
  local favor = Gear:Favor()
  local out = {}
  for slotName, rows in pairs(idx.out) do
    slotPause()
    if SLOT_INV[slotName] and not (slotName == "SecondaryHand" and twoHanded()) then
      local list, ranked = {}, {}
      for _, r in ipairs(rows) do
        if r.lo <= level and r.hi >= level then list[#list + 1] = r; ranked[r.item] = r end
      end
      tsort(list, function(a, b) return a.rank < b.rank end)
      local eq = equipped(slotName, ranked)
      local other = {}
      for _, inv in ipairs(SLOT_INV[slotName]) do
        local id = DR.WornId(inv)
        if id then other[id] = true end
      end
      local reachable, later = {}, nil
      for _, r in ipairs(list) do
        local f = idx.facts[r.item]
        local better = eq.empty or (eq.rank and r.rank < eq.rank and r.score >= (eq.score or 0) * K.SCORE_GAIN)
          or (not eq.rank and r.rank <= K.UNRANKED_TOP)
        if better and type(f) == "table" and not other[r.item] and count(r.item, true) == 0 then
          local c = { item = r.item, rank = r.rank, score = r.score }
          if reach(c, f, profs, favor) then reachable[#reachable + 1] = c
          elseif not later and not reachable[1] and c.later then later = { name = c.name, rank = c.rank, why = c.later, item = c.item } end
        end
      end
      if reachable[1] then
        -- best score wins; a much harder reach costs a rank or two
        tsort(reachable, function(a, b)
          local sa, sb = a.score - a.reach, b.score - b.reach
          if sa ~= sb then return sa > sb end
          return a.rank < b.rank
        end)
        local pick = reachable[1]
        local alt
        for i = 2, #reachable do
          local c = reachable[i]
          if c.how == pick.how and c.skill == pick.skill and (c.plan and c.plan.vendor and c.plan.vendor.npc)
            == (pick.plan and pick.plan.vendor and pick.plan.vendor.npc) then alt = c break end
        end
        if pick.how == "craft" and alt then
          pick.short, alt.short = short(pick.name, alt.name), short(alt.name, pick.name)
          pick.edge = edge(pick.item, alt.item, idx.class, idx.specName)
          alt.edge = edge(alt.item, pick.item, idx.class, idx.specName)
        end
        if eq.item then eq.name = itemName(eq.item) end
        out[#out + 1] = { slot = slotName, label = SLOT_LABEL[slotName] or slotName, eq = eq, pick = pick, alt = alt,
          later = later and later.rank < pick.rank and later or nil,
          gain = eq.empty and (1e6 + pick.score) or (pick.score - (eq.score or 0)) }
      end
    end
  end
  tsort(out, function(a, b) if a.gain ~= b.gain then return a.gain > b.gain end return a.slot < b.slot end)
  return out
end

-- The goals, best first (Tips, Craft, Waypoint and RewardUpgrade use them). #183: one build per (bags, level, quests,
-- skills, route step, equipment) value (Craft.Memo; equipment by Gear.equipGen, debounced), until something drops
-- Gear.cache (spec, talents, Favor, a merchant, the GearQuest index), at most Craft.MEMO.SEC (CACHE_SEC without it).
Gear.equipGen, Gear.gen = 0, 0
function Gear:Goals()
  local now = GetTime and GetTime() or 0
  local c = self.cache
  local C = DR.Craft
  local M = C and C.Memo
  -- #183: the build re-enters itself (Craft.RouteStop > the MAIL step's Bank:Candidates > Craft:KeepFor > Craft:Advise
  -- > Gear:CraftGoalFor): the inner call gets the last goals, or with none yet builds once more; only a deeper call is
  -- an error (the loop overflowed the C stack before #177's Bank guard).
  if self.goalsOwner then dropped(self) end
  local depth = self.goalsDepth or 0
  if depth > 0 then
    if self.lastGoals then
      if M then M.Served() end
      return self.lastGoals
    end
    if depth > 1 then
      if M then M.Reentry("Gear:Goals", self.goalsFlag) end
      return {}
    end
  end
  local key = M and (M.Key("bag", "level", "quest", "skills") .. ":" .. Gear.equipGen)
  if c then
    if M then
      if M.Hit(c, key) then return c.goals end
    elseif now - c.t < CACHE_SEC then
      return c.goals
    end
  end
  -- #114: in the game, the last goals now and the new ones in a job (Craft.JOBS, as #108's keep index): a
  -- rebuild inside the window's refresh takes 0.5 to 0.8 ms here, 6 to 10 in the client.
  local last = (c and c.goals) or self.lastGoals
  local J = C and C.JOBS
  if last and M and J and J.On() and not J.Inside() then
    J.Add("gear goals", Gear.GoalsJob, { self, n = 1 })
    M.Served()
    return last
  end
  -- #177: one walk of the route for every candidate's "when" (Craft.RouteStop), not one each
  local was = C and C.scope
  if C then C.scope = {} end
  self.goalsDepth = depth + 1
  if depth == 0 then self.goalsFlag = {} end
  local snap = M and M.Begin()
  local ok, goals
  if self.goalsSlice and depth == 0 and J and J.Inside() and not slicing then
    -- (Gear.GoalsJob: in a coroutine of its own, which catches its errors as pcall did; its pauses pass on as the job's)
    slicing, self.goalsOwner = coroutine.create(goalsNow), coroutine.running()
    ok, goals = coroutine.resume(slicing)
    while ok and coroutine.status(slicing) == "suspended" do
      coroutine.yield()
      ok, goals = coroutine.resume(slicing)
    end
    slicing, self.goalsOwner = nil, nil
  else
    ok, goals = pcall(goalsNow)
  end
  self.goalsDepth = depth
  -- what was built inside on the last goals is kept only until now (Craft.Memo: the cut's builds)
  if M and depth == 0 and snap ~= M.Begin() then M.EndCut() end
  if C then C.scope = was end
  if not ok then DR:Error("gear goals", goals); goals = {} end
  self.lastGoals = goals
  self.cache = { t = now, goals = goals }
  if M then M.Set(self.cache, key, false, "goals") end
  return goals
end

-- #114: the goals made again in Craft.JOBS' coroutine (Gear:Goals builds there: JOBS.Inside); the job's depth is raised
-- so no Craft.Pause inside yields. #1020: no pcall here, so the build's pauses between slots can yield the job.
function Gear.GoalsJob(self)
  local J = DR.Craft.JOBS
  local j = J.Enter()
  self.goalsSlice = true
  local goals = self:Goals()
  self.goalsSlice = nil
  J.Leave(j)
  return goals
end

-- #68: does the quest titled `title` reward a gear upgrade (a GearQuest-ranked item of your spec
-- and level that beats the equipped one, same rule as the goals) or is it a gear goal's source?
-- true, item name | false | nil (unknown: GearQuest not loaded or still indexing).
local rewardIdx -- {key, byQuest = {questName -> {{slot, item, rank, score}}}, ranked = {slot -> {item -> row}}}
function Gear:RewardUpgrade(q, title)
  if type(title) ~= "string" or title == "" then return nil end
  for _, g in ipairs(self:Goals() or {}) do
    local p = g.pick
    if p and p.how == "quest" and p.quest == title then return true, tostring(p.name or g.label) .. " (gear goal)" end
  end
  local idx = self:Index()
  if not idx then return nil end
  if not (rewardIdx and rewardIdx.key == idx.key and rewardIdx.idx == idx) then
    local level = myLevel()
    rewardIdx = { key = idx.key, idx = idx, byQuest = {}, ranked = {} }
    for slotName, rows in pairs(idx.out) do
      local ranked = {}
      rewardIdx.ranked[slotName] = ranked
      for _, r in ipairs(rows) do
        if r.lo <= level and r.hi >= level then
          ranked[r.item] = r
          local f = idx.facts[r.item]
          if type(f) == "table" and f.sourceType == "quest_reward" and type(f.questName) == "string" then
            local l = rewardIdx.byQuest[f.questName] or {}
            rewardIdx.byQuest[f.questName] = l
            l[#l + 1] = { slot = slotName, item = r.item, rank = r.rank, score = r.score }
          end
        end
      end
    end
  end
  for _, c in ipairs(rewardIdx.byQuest[title] or {}) do
    if SLOT_INV[c.slot] and not (c.slot == "SecondaryHand" and twoHanded()) then
      local eq = equipped(c.slot, rewardIdx.ranked[c.slot] or {})
      local better = eq.empty or (eq.rank and c.rank < eq.rank and c.score >= (eq.score or 0) * K.SCORE_GAIN)
        or (not eq.rank and c.rank <= K.UNRANKED_TOP)
      if better then return true, itemName(c.item) or ("item " .. c.item) end
    end
  end
  return false
end

Gear._.routeStop, Gear._.when = routeStop, when
