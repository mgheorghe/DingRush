-- Craft click part 2/2: the bag keeps, quest items you make, smelting recipes.
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
local K, DOT, LINE, LINE_NAME, GATHER = Craft.K, Craft._.DOT, Craft._.LINE, Craft._.LINE_NAME, Craft._.GATHER
local num, NF, money, itemName, count = Craft._.num, Craft._.NF, Craft._.money, Craft._.itemName, Craft._.count
local knownSpell, PCallJ, Pause, unitPrices = Craft._.knownSpell, Craft._.PCallJ, Craft._.Pause, Craft._.unitPrices
local plannable, naowhReagents, fmtYd = Craft._.plannable, Craft._.naowhReagents, Craft._.fmtYd
local routeStops, recipeName, patternName = Craft._.routeStops, Craft._.recipeName, Craft._.patternName
local stationFor = Craft._.stationFor

-- Keep the mats of recipes you know or can get soon (#54; bag marks, Live:ItemAdvice)
-- Your professions: UI.ReadProfessions, else Live's skill read.
function Craft.MyProfessions()
  local UI = DR.UI
  if UI and UI.ReadProfessions then
    local ok, l = pcall(UI.ReadProfessions)
    if ok and type(l) == "table" and #l > 0 then return l end
  end
  local L = DR.Live
  return L and type(L.profs) == "table" and L.profs or {}
end

function Craft.ProfRank(name)
  for _, p in ipairs(Craft.MyProfessions()) do
    if type(p) == "table" and p.name == name then return num(p.rank), num(p.max) end
  end
  return nil
end

-- A quest item a profession makes (#160, "Gearing Redridge": 4 Runed Copper Belt): the live router gives an item objective
-- with no drop, object or vendor source a craft step with its mats, never a hunt "around here". The maker: your scan,
-- Live's older recipes, Naowh's RecipeData, else the quest's own skill gate.

--   Craft.MadeBy(item, prof)  {prof, spell, name, learned (true/false/nil), reagents, made, skill, yellow, grey,
--                             diff, scanSkill, src} or nil

--   Craft.QuestCraft(item, n, prof, name)  {item, n, name, prof, verb, crafts, spell, learned, rank, skill, station,
--                             ups, colour, mats = {{item, name, need, have}}, shop = {{item, name, count, each, from}},
--                             cost, can = why not | nil}

-- The smelting recipes (#29, Classic; Forever's are the same): bar -> {name, spell, skill (the Mining it needs),
-- reagents {item = per smelt}, made (bars a smelt gives)}. Smelting is done at a forge.
Craft.SMELT = {
  [2840] = { name = "Smelt Copper", spell = 2657, skill = 1, reagents = { [2770] = 1 } },              -- Copper Bar
  [3576] = { name = "Smelt Tin", spell = 3304, skill = 65, reagents = { [2771] = 1 } },                -- Tin Bar
  [2841] = { name = "Smelt Bronze", spell = 2659, skill = 65, reagents = { [2840] = 1, [3576] = 1 }, made = 2 },
  [2842] = { name = "Smelt Silver", spell = 2658, skill = 75, reagents = { [2775] = 1 } },             -- Silver Bar
  [3575] = { name = "Smelt Iron", spell = 3307, skill = 125, reagents = { [2772] = 1 } },              -- Iron Bar
  [3577] = { name = "Smelt Gold", spell = 3308, skill = 155, reagents = { [2776] = 1 } },              -- Gold Bar
  [3859] = { name = "Smelt Steel", spell = 3569, skill = 165, reagents = { [3575] = 1, [3857] = 1 } },  -- Steel Bar
  [3860] = { name = "Smelt Mithril", spell = 10097, skill = 175, reagents = { [3858] = 1 } },          -- Mithril Bar
  [6037] = { name = "Smelt Truesilver", spell = 10098, skill = 230, reagents = { [7911] = 1 } },       -- Truesilver Bar
  [12359] = { name = "Smelt Thorium", spell = 16153, skill = 250, reagents = { [10620] = 1 } },       -- Thorium Bar
}

do
  local madeIdx -- item -> {line, e} from Naowh's RecipeData (nil until Naowh is loaded)
  function Craft.MadeReset() madeIdx = nil end
  local function naowhMade(item)
    if madeIdx == nil then
      local ns = NF()
      local data = ns and type(ns.RecipeData) == "table" and ns.RecipeData
      if not data then return nil end
      madeIdx = {}
      for line, d in pairs(data) do
        if type(d) == "table" and type(d.recipes) == "table" then
          for _, e in ipairs(d.recipes) do
            local it = type(e) == "table" and num(e.item)
            if it and e.spell and not madeIdx[it] then madeIdx[it] = { line = line, e = e } end
          end
        end
      end
    end
    return madeIdx[item]
  end
  local function withNaowh(out, item)
    local nw = naowhMade(item)
    if nw then
      local e = nw.e
      out.skill = out.skill or num(e.skill)
      out.yellow = out.yellow or num(e.yellow)
      out.grey = out.grey or num(e.grey)
      out.entry = e
    end
    return out
  end

  function Craft.MadeBy(item, prof)
    item = num(item)
    if not item then return nil end
    local lg = type(DingRushLog) == "table" and DingRushLog or {}
    for p, book in pairs(type(lg.recipes) == "table" and lg.recipes or {}) do
      if type(book) == "table" and type(book.recipes) == "table" then
        for id, r in pairs(book.recipes) do
          if type(r) == "table" and num(r.product) == item then
            return withNaowh({ prof = p, spell = num(id), name = r.name, learned = r.learned ~= false,
              reagents = type(r.reagents) == "table" and r.reagents or nil, made = num(r.made) or 1, grey = num(r.grey),
              diff = r.diff, scanSkill = num(book.skill), src = "scan" }, item)
          end
        end
      end
    end
    local live = type(lg.live) == "table" and type(lg.live.recipes) == "table" and lg.live.recipes or {}
    for p, list in pairs(live) do
      for name, r in pairs(type(list) == "table" and list or {}) do
        if type(r) == "table" and num(r.product) == item then
          local rank = type(lg.live.recipesRank) == "table" and num(lg.live.recipesRank[p]) or nil
          return withNaowh({ prof = p, spell = num(r.id), name = name, learned = true,
            reagents = type(r.reagents) == "table" and r.reagents or nil, made = 1, diff = r.color, scanSkill = rank,
            src = "live" }, item)
        end
      end
    end
    local nw = naowhMade(item)
    if nw then
      local e = nw.e
      local spell = num(e.spell)
      local reagents, made = naowhReagents(spell)
      local learned
      if IsPlayerSpell then learned = knownSpell(spell) end
      return { prof = LINE_NAME[nw.line] or prof, spell = spell, learned = learned, reagents = reagents, made = made or 1,
        skill = num(e.skill), yellow = num(e.yellow), grey = num(e.grey), entry = e, src = "naowh" }
    end
        -- #29: smelting, from our own table (Craft.SMELT: the bar, its ore, the Mining it needs)
    local sm = Craft.SMELT[item]
    if sm then
      return { prof = "Mining", spell = sm.spell, learned = IsPlayerSpell and knownSpell(sm.spell) or nil,
        reagents = sm.reagents, made = sm.made or 1, skill = sm.skill, yellow = sm.skill + 25, grey = sm.skill + 75,
        recipe = sm.name, src = "prior" }
    end
    if prof then return { prof = prof, src = "quest" } end
    return nil
  end

  local DO_VERB = { Mining = "Smelt", Cooking = "Cook", ["First Aid"] = "Make" }
  function Craft.CraftVerb(prof) return DO_VERB[prof] or "Craft" end
  function Craft.QuestCraft(item, n, prof, name)
    local r = Craft.MadeBy(item, prof)
    if not (r and r.prof) then return nil end
    n = max(1, floor(num(n) or 1))
    local made = max(1, num(r.made) or 1)
    local c = { item = num(item), n = n, prof = r.prof, spell = r.spell, learned = r.learned, src = r.src,
      crafts = ceil(n / made), skill = r.skill, verb = DO_VERB[r.prof] or "Craft", mats = {}, shop = {}, cost = 0, ups = 0 }
    c.name = name or itemName(c.item) or r.name or ("item " .. tostring(item)) -- (the quest data's name: the log's)
    c.station = (r.prof == "Mining" and "Forge") or stationFor(r.prof, r.spell)
    -- can you make it? (no profession list at all: not known, so not held against you)
    local rank = Craft.ProfRank(r.prof)
    c.rank = rank
    if not rank and #Craft.MyProfessions() > 0 then
      c.can = format("you don't have %s", r.prof)
    elseif rank and r.learned ~= true and r.skill and rank < r.skill then
      c.can = format("its recipe needs %s %d (you have %d)", r.prof, r.skill, rank)
    end
    -- the mats: what the crafts need, what you hold (bags and bank), what to buy and at what price
    local prices = {}
    for m0, p0 in pairs(r.reagents or {}) do
      local mat, per = num(m0), num(p0) or 1
      if mat then
        local need, have = per * c.crafts, count(mat, true)
        c.mats[#c.mats + 1] = { item = mat, name = itemName(mat), need = need, have = have }
        if have < need then
          local u = unitPrices(prices, mat)
          c.shop[#c.shop + 1] = { item = mat, name = itemName(mat), count = need - have, each = u.buy, from = u.from,
            est = u.est }
          c.cost = c.cost + (need - have) * (u.buy or 0)
        end
      end
    end
    tsort(c.mats, function(a, b) return a.item < b.item end)
    tsort(c.shop, function(a, b) return a.item < b.item end)
    -- the skill-ups the crafts give at your skill (a grey recipe: none)
    if rank then
      local rr = { yellow = r.yellow, grey = r.grey, diff = r.diff, scanSkill = r.scanSkill, learned = r.learned ~= false,
        skill = r.skill }
      if rr.grey and not rr.yellow and rr.scanSkill then rr.yellow = Craft.EstimateYellow(rr.grey, rr.diff, rr.scanSkill) end
      local k = rank
      for _ = 1, c.crafts do
        local ch = Craft.Chance(rr, floor(k))
        c.ups, k = c.ups + ch, k + ch
      end
      c.colour = Craft.Colour(rr, rank)
    end
    return c
  end

  -- #160: the quest crafts of profession prof, for the profession row's hover: the route's craft steps not done yet
  -- and the quests the live plan left off as not worth their time (Replan.SideCrafts): {{label, text, side}}.
  function Craft.QuestCrafts(prof)
    local out, seen = {}, {}
    local N = DR.Nav
    for j, s in ipairs(N and type(N.steps) == "table" and N.steps or {}) do
      local c = type(s) == "table" and s.type == "COMPLETE" and s.craft
      if type(c) == "table" and c.prof == prof and not (N.Satisfied and N:Satisfied(s, false, j)) then
        seen[s.q or 0] = true
        out[#out + 1] = { label = tostring(s.name or "quest"), text = Craft.CraftLine(c) .. (c.can and (DOT .. c.can) or "") }
      end
    end
    local RP = DR.Replan
    for _, e in ipairs(RP and RP.SideCrafts and RP.SideCrafts() or {}) do
      if type(e) == "table" and not seen[e.q or 0] then
        local parts = {}
        for _, c in ipairs(type(e.crafts) == "table" and e.crafts or {}) do
          if c.prof == prof then parts[#parts + 1] = format("%d %s", tonumber(c.n) or 1, tostring(c.name)) end
        end
        if #parts > 0 then
          out[#out + 1] = { label = format("%s%s", e.level and format("[%d] ", e.level) or "", tostring(e.name or "quest")),
            text = table.concat(parts, ", ") .. DOT .. "a side task: " .. tostring(e.why or "off the leveling plan"), side = true }
        end
      end
    end
    return out
  end

  function Craft.CraftLine(c)
    if type(c) ~= "table" then return "" end
    local skill = c.skillTo and DR.ProfGate.Line(c) -- #1394: "Make 7 Linen Bandage: 5 Linen Cloth short"
    if skill then return skill end
    return format("%s %d %s (%s)", tostring(c.verb or "Craft"), num(c.n) or 1, tostring(c.name or "?"), tostring(c.prof or "?"))
  end

  -- The hover of a craft step: {{label, value}}.
  function Craft.CraftTip(c)
    local out = {}
    if type(c) ~= "table" then return out end
    local recipe = (c.learned == true and "known") or (c.learned == false and format("learn it at a %s trainer", tostring(c.prof)))
      or format("not scanned yet (open %s once)", tostring(c.prof))
    out[#out + 1] = { "Recipe", c.can or recipe }
    if c.rank then
      out[#out + 1] = { "Skill-ups", (c.ups or 0) >= 0.5 and format("~%d at %d", floor(c.ups + 0.5), c.rank)
        or format("none at %d (%s)", c.rank, tostring(c.colour or "gray")) }
    end
    for _, m in ipairs(c.mats or {}) do
      out[#out + 1] = { tostring(m.name or ("item " .. tostring(m.item))), format("%d (have %d)", m.need or 0, m.have or 0) }
    end
    for _, s in ipairs(c.shop or {}) do
      local at = (type(s.at) == "table" and s.at.name and ("at " .. tostring(s.at.name)))
        or (s.from == "vendor" and "a vendor") or (s.est and "the auction house, or make them") or "the auction house"
      out[#out + 1] = { "Buy " .. tostring(s.name or ("item " .. tostring(s.item))),
        format("%d, %s each, %s", s.count or 0, money(s.each or 0), at) }
    end
    if #(c.mats or {}) > 0 and #(c.shop or {}) == 0 then out[#out + 1] = { "Materials", "all in your bags or bank" } end
    if c.station then out[#out + 1] = { "Where", "at the nearest " .. tostring(c.station):lower() } end
    return out
  end
end

-- The route's side goals, trainer stops and your level, as the UI passes them to Craft:Advise.
function Craft.RouteContext()
  local Nav = DR.Nav
  local side = Nav and Nav.route and Nav.route.side
  local okS, stops = pcall(function() return Nav and Nav.route and Nav.TrainerStops and Nav:TrainerStops() end)
  local myLevel
  if UnitLevel then local ok, lv = pcall(UnitLevel, "player"); myLevel = ok and num(lv) or nil end
  return side, okS and type(stops) == "table" and stops or nil, myLevel
end

-- "sold by Tharynn Bouden, 40 yd", "trainer Eldrin, in ~6 quests"
local function srcPhrase(info)
  local pick = info and info.pick
  local who = pick and type(pick.src) == "table" and pick.src.name and tostring(pick.src.name) or nil
  local where
  if pick and pick.d and pick.d <= K.HERE_YD and not pick.route then where = "here"
  elseif pick and pick.d and pick.d <= K.SOON_YD and not pick.route then where = fmtYd(pick.d)
  elseif pick and pick.when then where = pick.when end
  local tail = where and (", " .. where) or ""
  if info and info.kind == "trainer" then return who and ("trainer " .. who .. tail) or ("at the trainer" .. tail) end
  return "sold by " .. (who or "a vendor") .. tail
end

-- #307: seen holds one keep build's bag counts (item -> n), so a reagent costs one GetItemCount per build, not one per
-- recipe (~2,050 calls a build in the plan window); a bag change while the build runs across frames drops them.
local function bagHas(r, seen)
  local g = DR.Gen and DR.Gen.bag
  if seen.gen ~= g then for k in pairs(seen) do seen[k] = nil end; seen.gen = g end
  for item in pairs(r.reagents or {}) do
    local n = seen[item]
    if n == nil then n = count(item, false); seen[item] = n end
    if n > 0 then return true end
  end
  return false
end

-- the skill p's advice reaches (its plan to the milestone), at least your rank
local function keepReach(self, p, side, ahead, myLevel)
  local okA, adv = PCallJ(self.Advise, self, p, side, ahead, myLevel)
  return max(p.rank, okA and type(adv) == "table" and num(adv.reach) or 0)
end

-- Adds to idx (item -> entry) every reagent of p's recipes that (a) still give skill at your skill, (b) are learned or
-- obtainable soon (Craft.RecipeSource), (c) need a skill you have or the plan reaches. Only recipes with a reagent in the
-- bags are looked at. A learned recipe beats one to get; then the shorter detour. Returns the reach it read.
function Craft:AddKeeps(idx, p, side, ahead, myLevel, here, rstops, seen)
  local book = self:Book(p.name, p.rank)
  if not book then return end
  seen = seen or {}
  local reach = keepReach(self, p, side, ahead, myLevel)
  local opts = { ahead = ahead, myLevel = myLevel, max = p.max, here = here, stops = rstops }
  for _, r in ipairs(book) do
    Pause(0) -- #108: in the keep index's job, a slice ends here
    if next(r.reagents or {}) and bagHas(r, seen) then
      local need = r.skill or 0
      local learned = r.learned or knownSpell(r.id)
      local alive = Craft.Chance(r, max(p.rank, need)) > 0
      local skillOK = learned or need <= p.rank or need <= reach
      local src
      if alive and skillOK and not learned and plannable(r) then src = Craft.RecipeSource(r, p.name, opts) end
      if alive and skillOK and (learned or (src and src.soon)) then
        local e = { prof = p.name, rid = r.id, recipe = recipeName(r), learned = learned and true or false,
          pattern = not learned and r.entry and patternName(r, p.name) or nil, src = src,
          to = r.grey and min(r.grey, p.max) or nil, greyAt = r.grey, sec = learned and -1 or src.sec }
        for item in pairs(r.reagents) do
          local old = idx[item]
          if not old or e.sec < old.sec then idx[item] = e end
        end
      end
    end
  end
  return reach
end

-- item -> entry for the bags. #183: rebuilt when the bags, skills, quests, equipment, level, zone or route step
-- change (Craft.Memo.Key), you move (the "40 yd" texts), it is marked dirty (a merchant scan) or Craft.MEMO.SEC old.
local KEEP_KEYS = { "skills", "equip", "zone", "level" } -- (#1023: the bag and quest marks first, keepKey)
local unpackK = table.unpack or unpack
local KEEP_NAMES = Craft.Memo.Names({ "bag", "quest" }, KEEP_KEYS)
local function keepKey()
  return Craft.BagKey() .. ":" .. Craft.QuestMark() .. ":" .. Craft.Memo.Key(unpackK(KEEP_KEYS))
end
-- #114: the dirty marks are counted (Craft.keepMarks: a mark and the keep build that clears it count one each), so
-- LaterIndex can tell the mark its index was made under from a new one. Every mark goes through MarkKeepDirty
-- (tests/test_v114_keepdirty.py holds it).
Craft.keepMarks = 0
function Craft.MarkKeepDirty()
  Craft.keepDirty = true
  Craft.keepMarks = Craft.keepMarks + 1
end
function Craft:KeepIndex()
  local now = GetTime and GetTime() or 0
  local c = self.keepIdx
  -- #177: never a build inside a build (the route context asks every step if it is done, and the bank alt's MAIL
  -- step asks DR.Bank, whose decisions ask this index): the last index, or none yet
  if self.keepBuilding and Craft.JOBS.On() then Craft.Memo.Served() end -- (#108: being made in a job: what is built on it is made again)
  if self.keepBuilding then return c and c.idx or {} end
  local key = keepKey()
  if c and not self.keepDirty and Craft.Memo.Hit(c, key, true) then return c.idx end
  local J = Craft.JOBS
  -- #171: not inside an advice build (Compute -> a MAIL step -> DR.Bank -> KeepFor): AddKeeps would ask that
  -- advice again. The last index; in a job the new one in its own job, else at the next call outside
  local why = J.Counting() and ("keep: " .. (self.keepDirty and "marked" or Craft.Memo.Why(c, key, true, KEEP_NAMES))) or nil
  if Craft.AdviseOpen() then
    if J.Inside() then J.Add("keep", Craft.KeepJob, { self, key, n = 2 }, Craft.KeepErr, true, why); Craft.Memo.Served() end
    return c and c.idx or {}
  end
    -- #108: in the game the last index now (none before the first: Craft.KeepPending says so), the new one in a job
  if J.On() and not J.Inside() then
    J.Add("keep", Craft.KeepJob, { self, key, n = 2 }, Craft.KeepErr, true, why)
    Craft.Memo.Served()
    return c and c.idx or {}
  end
  self.keepBuilding = true
  local snap = Craft.Memo.Begin()
  local okB, idx = pcall(DR.Perf.Time, "craft: keep index", self.KeepBuild, self, now)
  self.keepBuilding = false
  if not okB then DR:Error("craft keep index", idx); return c and c.idx or {} end
  if self.keepIdx then Craft.Memo.Set(self.keepIdx, key, true, "keep", snap) end
  return idx
end

-- #1023: what one profession's part reads: its rank, max, goal and recipe book, your level, the advice's inputs
local function partKey(p, side, ahead, myLevel)
  local s = side and side[p.name]
  return format("%s:%s:%s:%s:%d:", tostring(p.rank), tostring(p.max), tostring(myLevel), tostring(type(s) == "table" and s.goal),
    Craft.BookMark(p.name)) .. Craft.BagKey(p.name) .. ":" .. Craft.QuestMark() .. ":"
    .. Craft.Memo.Key("equip", "zone", "level") .. ":" .. tostring(Craft.holdVer or 0)
end

function Craft:KeepBuild(now)
  if self.keepDirty then self.keepParts = nil end -- (a dirty mark makes every part again)
  self.keepDirty = false
    -- (#114: the clear counts too, so an index made under the mark before this build is never taken for one made
    -- under the next mark, even when that mark is a bare keepDirty = true with no MarkKeepDirty)
  Craft.keepMarks = Craft.keepMarks + 1
  local idx = {}
  local side, stops, myLevel = Craft.RouteContext()
  Pause(0) -- #108: in the keep index's job
  local here, rstops = routeStops()
  Pause(0)
  local seen = {} -- #307: the build's bag counts, shared by the professions
  -- #1023: each profession's part is kept while its own inputs hold (partKey, where you stand); the index is the
  -- parts merged in profession order by the same rule as inside one (the shorter detour wins, the first on a tie)
  local parts = self.keepParts or {}
  self.keepParts = parts
  for _, p in ipairs(Craft.MyProfessions()) do
    if type(p) == "table" and p.name and LINE[p.name] and not GATHER[p.name] and (num(p.rank) or 0) > 0
      and (num(p.max) or 0) > 0 and not Craft.Quiet(p.name) then -- #109: a quiet profession keeps nothing
      local ahead = Craft.AheadFor(stops, p.name)
      local pk = partKey(p, side, ahead, myLevel)
      local part = parts[p.name]
      local reach = part and self:Book(p.name, p.rank) and keepReach(self, p, side, ahead, myLevel)
      if not (part and part.reach == reach and Craft.Memo.Same(part.ahead, ahead) and Craft.Memo.Hit(part, pk, true)) then
        part = { idx = {}, ahead = Craft.Memo.Copy(ahead) }
        local ok, err = PCallJ(self.AddKeeps, self, part.idx, p, side, ahead, myLevel, here, rstops, seen)
        part.reach = err -- (AddKeeps returns the advice's reach it read)
        if ok then parts[p.name] = Craft.Memo.Set(part, pk, true)
        else parts[p.name] = nil; DR:Error("craft keep " .. tostring(p.name), err) end
      end
      for item, e in pairs(part.idx) do
        local old = idx[item]
        if not old or e.sec < old.sec then idx[item] = e end
      end
    end
  end
  self.keepIdx = { t = now, idx = idx }
  return idx
end

-- #108: the keep index made in a job (Craft.JOBS: the loops pause; the advice it asks for is made in it). Never cut.
function Craft.KeepJob(self, key)
  Craft.JobWalk()
  self.keepBuilding = true
  local idx = self:KeepBuild(GetTime and GetTime() or 0)
  self.keepBuilding = false
  Craft.Memo.Set(self.keepIdx, key, true, "keep")
  return idx
end
-- #141: a raise in the keep job clears its flag, else KeepIndex serves the old index and KeepAhead waits for ever
function Craft.KeepErr(_, self) self.keepBuilding = false end
-- #108: the keep index is not made yet or being made again (a decision on it is not kept: DR.Bank)
function Craft.KeepPending() return Craft.JOBS.byKey.keep ~= nil end

-- The live plan's nodes read the keep index (Nodes.Bags, DR.Bank's decisions, #114); stale, it took 18-30 ms in the plan's
-- slice. The plan asks here first, where the index's job yields a step a frame, at most KEEP_WAIT s (the trade window or a
-- cast hold the jobs); then the nodes make it themselves.
local KEEP_WAIT, KEEP_FRAMES = 3, 400
function Craft.KeepAhead(wait)
  local J = Craft.JOBS
  if debugprofilestop == nil or Craft.MEMO.off or J.off or Craft.keepBuilding or J.Held() then return false end
  local c = Craft.keepIdx
  local key = keepKey()
  if c and not Craft.keepDirty and Craft.Memo.HitNow(c, key, true) then return false end
  if not J.byKey.keep then
    local why = J.Counting() and ("keep: " .. (Craft.keepDirty and "marked" or Craft.Memo.Why(c, key, true, KEEP_NAMES))) or nil
    J.Add("keep", Craft.KeepJob, { Craft, key, n = 2 }, Craft.KeepErr, nil, why)
  end
  J.Now("keep") -- (#1011: the plan waits for it)
  local t0, k = GetTime and GetTime() or 0, 0
  while J.byKey.keep and k < KEEP_FRAMES and (GetTime and GetTime() or 0) - t0 < KEEP_WAIT do
    k = k + 1
    if not J.Held() then J.Step() end
    if not J.byKey.keep then break end
    wait()
  end
  return J.byKey.keep == nil
end

-- nil, or {why, text = "Keep: Boar Ribs -> Recipe: Dry Pork Ribs (sold by Tharynn Bouden,
-- 40 yd), +skill to 75", prof, recipe, greyAt, learned} for one item.
function Craft:KeepFor(item)
  local e = item and self:KeepIndex()[item]
  if not e then return nil end
  local what = e.learned and e.recipe or (e.pattern or e.recipe)
  local why = format("%s -> %s (%s)%s", itemName(item) or ("item " .. tostring(item)), tostring(what),
    e.learned and "known" or srcPhrase(e.src), e.to and format(", +skill to %d", e.to) or "")
  return { why = why, text = "Keep: " .. why, prof = e.prof, recipe = e.rid, greyAt = e.greyAt, learned = e.learned }
end

-- #172: mats for skill-ups you reach later (held by the bank alt, DR.Bank): item -> {prof, skill, recipe} for a reagent
-- of a learned or plannable recipe that needs LATER.GAP to LATER.SPAN points more than you have, below its grey. One
-- that gives skill now is KeepFor's. At most MEMO.SEC; while keepDirty waits for the keep job, the index is kept (#114).
Craft.LATER = { GAP = 10, SPAN = 100, SEC = 30 }
function Craft:LaterIndex()
  local now = GetTime and GetTime() or 0
  local c = self.laterIdx
  local key = keepKey()
  local dirty = self.keepDirty
  if c and (not dirty or c.dirtyAt == Craft.keepMarks) and Craft.Memo.Hit(c, key) then return c.idx end
  local idx = {}
  for _, p in ipairs(Craft.MyProfessions()) do
    local rank = type(p) == "table" and num(p.rank) or nil
    if rank and rank > 0 and p.name and LINE[p.name] and not GATHER[p.name] and not Craft.Quiet(p.name) then
      local okB, book = pcall(self.Book, self, p.name, rank)
      for _, r in ipairs(okB and type(book) == "table" and book or {}) do
        local need = num(r.skill) or num(r.yellow)
        if need and need >= rank + Craft.LATER.GAP and need <= rank + Craft.LATER.SPAN
          and (not r.grey or r.grey > need) and plannable(r) then
          for item in pairs(r.reagents or {}) do
            local old = idx[item]
            if not old or need < old.skill then idx[item] = { prof = p.name, skill = need, recipe = recipeName(r) } end
          end
        end
      end
    end
  end
  self.laterIdx = Craft.Memo.Set({ t = now, idx = idx, dirtyAt = dirty and Craft.keepMarks or nil }, key, false, "later")
  return idx
end

function Craft:LaterFor(item)
  if not item then return nil end
  return self:LaterIndex()[item]
end
