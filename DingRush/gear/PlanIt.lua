-- Plan it (#1238): the plan that puts one item in your bags. The game and the server (server/app/gearplan.py) run this one
-- file on DingRush_Gear_Time/PlanData.lua, so both give the same plan. Pure: nothing of the game's.
-- The data's packed text: the head of tools/gear_plans.py, which writes it.
local _, DR = ...
local G = {}
DR.GearPlan = G

local format, floor, tonumber, tostring, ipairs = string.format, math.floor, tonumber, tostring, ipairs
local RANKS = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
local FLOOR = { -42000, -6000, -3000, 0, 3000, 9000, 21000, 42000 }
local TIERS = { 75, 150, 225, 300 } -- a trainer teaches a profession up to one of these
local QUEST = { q = "quest", a = "accept", o = "objective", t = "turnin" }
local NEED = { k = "kill", t = "talk", o = "object" }
local WHY = {
  rank = "it needs a PvP rank",
  quest = "your character can't do its quest",
  world = "it drops all over the world and from no one place",
  drop = "we don't know where its boss stands",
  vendor = "we don't know where its seller stands",
  rep = "we don't know where its seller stands",
  event = "it comes from a world event",
  craft = "we don't know its recipe",
}
local NONE = "we know no way to get it"
local LINE = { Alchemy = 171, Blacksmithing = 164, Enchanting = 333, Engineering = 202, Leatherworking = 165, Tailoring = 197, Cooking = 185,
  ["First Aid"] = 129, Mining = 186 } -- (the client's skill lines, tools/gear_plans.py PROFS)
local KIND = { Q = "quest", D = "dungeon", V = "vendor", R = "reputation", C = "craft" }

-- Why a way is not open, in PlanDerive's shape (docs/PLANPOOL.md, "Why not")
local function shut(why, text) return { why = why, state = "shut", text = text } end

local function data() return DR.GearPlanData end
local function field(text, key)
  local _, b = (text or ""):find(";" .. tostring(key) .. "=", 1, true)
  return b and text:sub(b + 1, text:find(";", b + 1, true) - 1) or nil
end
local function split(text, sep)
  local out = {}
  for w in (text or ""):gmatch("[^" .. sep .. "]+") do out[#out + 1] = w end
  return out
end
local function has(mask, bit) -- (a race's bit can be 2^33: no bit library)
  mask = tonumber(mask) or 0
  return mask == 0 or not bit or floor(mask / bit) % 2 == 1
end
local function put(step, text)
  local m, x, y = (text or ""):match("@(%d+),([%d.]+),([%d.]+)")
  if m then step.map, step.x, step.y = tonumber(m), tonumber(x), tonumber(y) end
  return step
end
local function sellerAt(npc)
  local at = field(data().sellers, npc)
  return at and put({ npc = tonumber(npc) }, "@" .. at) or nil
end
local function auction(who, item, n)
  local a = data().ah[who.side]
  return { t = "buy", item = item, n = n or 1, from = "ah", map = a.map, x = a.x, y = a.y }
end
local function buyFrom(npc, item, n)
  local s = sellerAt(npc)
  if not s then return nil end
  s.t, s.item, s.n = "buy", item, n or 1
  return s
end

local function needs(text)
  local out = {}
  for w in text:gmatch("[^,]+") do
    local k, id = w:match("^(%a)(%d+)")
    local n = { t = NEED[k], item = tonumber(w:match(">(%d+)")), n = tonumber(w:match("%*(%d+)")), q = tonumber(w:match("/(%d+)")) }
    n[k == "o" and "object" or "npc"] = tonumber(id)
    out[#out + 1] = n
  end
  return out
end

-- The steps of a quest line for a side, without what `done(quest)` says is behind you (and the goods bought for it); nil: no line
function G.Line(q, side, done)
  local text = data() and field(data().lines[side], q)
  if not text then return nil end
  local out, pend = {}, {}
  for w in text:gmatch("%S+") do
    local k = w:sub(1, 1)
    if k == "b" then
      local item, n = w:match("^b(%d+)%*(%d+)")
      local s = w:find("$", 1, true) and auction({ side = side }, tonumber(item), tonumber(n))
        or put({ t = "buy", item = tonumber(item), n = tonumber(n), npc = tonumber(w:match("%^(%d+)")) }, w)
      pend[#pend + 1] = s
    elseif k == "d" then
      local place, list = w:match("^d(%d+):(.*)$")
      local left = {}
      for _, n in ipairs(needs(list)) do if not (n.q and done and done(n.q)) then left[#left + 1] = n end end
      if #left > 0 then
        for _, s in ipairs(pend) do out[#out + 1] = s end
        pend = {}
        out[#out + 1] = { t = "dungeon", name = data().places[tonumber(place)], needs = left }
      end
    else
      local id = tonumber(w:match("^%a(%d+)"))
      if not (done and done(id)) then
        for _, s in ipairs(pend) do out[#out + 1] = s end
        out[#out + 1] = put({ t = QUEST[k], q = id }, w)
      end
      pend = {}
    end
  end
  return out
end

local ways -- (a craft's recipe has ways of its own)

-- Step s waits for these steps of its plan: number() writes them as `after` (#1335)
local waits = setmetatable({}, { __mode = "k" })
local function after(s, steps)
  local t = waits[s] or {}
  for _, x in ipairs(steps) do t[#t + 1] = x end
  waits[s] = t
  return s
end
local function number(steps)
  local at = {}
  for i, s in ipairs(steps) do at[s] = i end
  for i, s in ipairs(steps) do
    for _, x in ipairs(waits[s] or {}) do
      if at[x] and at[x] ~= i then s.after = s.after or {}; s.after[#s.after + 1] = at[x] end
    end
  end
  return steps
end

local function append(to, list) for _, s in ipairs(list) do to[#to + 1] = s end return to end

-- Your points with a faction (the game's log keeps them by the id as text)
local function points(who, faction) return who.reps and (who.reps[faction] or who.reps[tostring(faction)]) or 0 end

-- The quests that raise a standing, the most first, until it is reached: their steps, and the points they give
local function raise(who, faction, want)
  local have, gain, steps, seen = points(who, faction), 0, {}, {}
  for _, w in ipairs(split(field(data().standings[who.side], faction), ",")) do
    if have + gain >= want then break end
    local q, n, lv = w:match("^(%d+):(%d+):(%d+)$")
    q = tonumber(q)
    if not (who.done and who.done(q) or who.shut and who.shut(q)) and (not who.level or who.level >= tonumber(lv)) then
      for _, s in ipairs(G.Line(q, who.side, who.done) or {}) do
        if not (s.q and seen[s.q]) then steps[#steps + 1] = s end
      end
      for _, s in ipairs(steps) do if s.q and s.t ~= "accept" then seen[s.q] = true end end
      gain = gain + tonumber(n)
    end
  end
  return steps, have + gain
end

local function byRep(who, item, text)
  local npc, faction, rank = text:match("^R(%d+)%.(%d+)%.(%d+)$")
  faction, rank = tonumber(faction), tonumber(rank)
  local buy = buyFrom(npc, item)
  if not buy then return nil, WHY.rep end
  local steps, want, reason = {}, FLOOR[rank], nil
  if not (who.reps and points(who, faction) >= want) then
    local got
    steps, got = raise(who, faction, want)
    if got < want then
      buy.hint = format("Needs %s: the quests here leave you %d short.", RANKS[rank], want - got)
      reason = who.reps and { why = "standing", state = "waits", faction = faction, need = want, have = points(who, faction) } or nil
    end
  end
  buy.hint = buy.hint or format("Needs %s with %s.", RANKS[rank], data().factions[faction] or "its faction")
  steps[#steps + 1] = after(buy, steps) -- (the standing those quests give)
  return steps, nil, reason
end

local function byDrop(item, text)
  local place, npc, chance = text:match("^D(%d+)%.(%d+)%.(%d+)$")
  local name = data().places[tonumber(place)]
  local pct = tonumber(chance) / 100
  local hint = pct > 0 and pct < 100 and format(pct < 1 and "It drops %.2f%% of the time: run it again until it does."
    or "It drops %.0f%% of the time: run it again until it does.", pct) or nil
  return { { t = "dungeon", name = name, needs = { { t = "kill", npc = tonumber(npc), item = item } }, hint = data().bring[name] or hint } }
end

-- Learning a craft: its specialization's quests, then the trainer or the recipe
local function learn(who, prof, skill, text)
  local why
  for _, w in ipairs(split(text, "&")) do
    if w == "T" then
      for _, cap in ipairs(TIERS) do
        local at = cap >= skill and field(data().trainers[who.side], prof .. "." .. cap)
        if at then
          return { put({ t = "train", npc = tonumber(at:match("^%d+")), name = prof .. " trainer", prof = prof, text = "learn the recipe" }, at) }
        end
      end
    else
      local id, sold, way = w:match("^(%d+)(%$?)~(.+)$")
      local steps, no = ways(who, tonumber(id), sold == "$", way)
      if steps then return steps end
      why = why or no
    end
  end
  return nil, "its recipe: " .. (why or NONE)
end

local function material(who, w)
  local id, n, rest = w:match("^(%d+)%*(%d+)(.*)$")
  id, n = tonumber(id), tonumber(n)
  if who.have and who.have(id) >= n then return {} end
  local how = rest:sub(1, 1)
  if how == "$" then return { auction(who, id, n) } end
  if how == "^" then
    local a, h = rest:match("^%^(%d+)%^?(%d*)$")
    return { buyFrom(who.side == "H" and h ~= "" and h or a, id, n) }
  elseif how == ">" then
    local place, npc = rest:match("^>(%d+)%.(%d+)$")
    return { { t = "dungeon", name = data().places[tonumber(place)], needs = { { t = "kill", npc = tonumber(npc), item = id, n = n > 1 and n or nil } } } }
  end
  return nil
end

local function byCraft(who, item, spell)
  local text = field(data().crafts, spell)
  if not text then return nil, WHY.craft end
  local prof, skill, a, h, recipe, mats = text:match("^([^.]+)%.(%d+)%.(%d+)%.(%d+)#([^#]*)#(.*)$")
  skill = tonumber(skill)
  local rank = who.profs and (who.profs[prof] or 0)
  local short = rank and rank < skill and { why = "skill", state = "waits", skill = LINE[prof], need = skill, have = rank } or nil
  if rank == 0 then return nil, "it needs " .. prof .. ", which you don't have", short end
  local steps = {}
  if not (who.knows and who.knows(tonumber(spell))) then
    local spec = tonumber(who.side == "H" and h or a)
    if spec > 0 and not (who.done and who.done(spec)) then
      local line = G.Line(spec, who.side, who.done)
      if not line then return nil, "we don't know the quest of its specialization" end
      append(steps, line)
    end
    local got, why = learn(who, prof, skill, recipe)
    if not got then return nil, why end
    if steps[1] then after(got[#got], steps) end -- (its specialization first)
    append(steps, got)
  end
  for _, w in ipairs(split(mats, ",")) do
    local got = material(who, w)
    if not got then return nil, "one of its materials has no source we know" end
    append(steps, got)
  end
  steps[#steps + 1] = after({ t = "craft", item = item, n = 1, prof = prof, hint = rank and rank < skill
    and format("Needs %s %d, you have %d.", prof, skill, rank) or format("Needs %s %d.", prof, skill) }, steps) -- (the recipe, the materials)
  return steps, nil, short
end

-- A quest line whose quest is taken or handed in inside a dungeon and done outside (#1581): that talk is a step of its own, as
-- the run would count the whole quest as its own
local function outside(line)
  local work, past, out = {}, {}, {}
  for _, s in ipairs(line) do if s.t == "objective" then work[s.q] = true end end
  for _, s in ipairs(line) do
    local talks, left = {}, {}
    for _, n in ipairs(s.t == "dungeon" and s.needs or {}) do
      local own = n.t == "talk" and n.q and work[n.q]
      if own then talks[#talks + 1] = { t = past[n.q] and "turnin" or "accept", q = n.q } else left[#left + 1] = n end
    end
    if s.t == "objective" then past[s.q] = true end
    if #talks > 0 then s.needs = left end
    if #talks == 0 or #left > 0 then out[#out + 1] = s end
    for _, x in ipairs(talks) do out[#out + 1] = x end
  end
  return out
end

-- Way text of an item -> its steps, or nil and why in words; and the reason it is not open (PlanDerive's shape), nil when it is
local function way(who, item, text)
  local k, rest = text:sub(1, 1), text:sub(2)
  if k == "Q" then
    local q, races, classes = rest:match("^(%d+)%.(%d+)%.(%d+)$")
    if not has(races, who.race) then return nil, WHY.quest, shut("race") end
    if not has(classes, who.class) then return nil, WHY.quest, shut("class") end
    local line = G.Line(q, who.side, who.done)
    if line and #line == 0 then return nil, "you have done its quest" end
    return line and outside(line), WHY.quest
  elseif k == "D" then return byDrop(item, text)
  elseif k == "V" then
    local buy = buyFrom(rest, item)
    return buy and { buy }, WHY.vendor
  elseif k == "R" then return byRep(who, item, text)
  elseif k == "C" then return byCraft(who, item, rest)
  elseif k == "!" then
    local name = data().places[tonumber(rest)]
    local why = name .. " is not open in Forever yet"
    local no = shut("closed", why)
    no.place, no.raid = name, true
    return nil, why, no
  end
  return nil, WHY[rest] or NONE
end

-- The ways of an item's text that are for who's side: { { kind, way text } }
local function listed(who, text)
  local out = {}
  for _, w in ipairs(split(text, "|")) do
    local side, rest = w:match("^([AH]):(.+)$")
    local kind, x = (rest or w):match("^(%a+):(.+)$")
    if not side or side == who.side then out[#out + 1] = { kind or KIND[w:sub(1, 1)], x or rest or w } end
  end
  return out
end

-- The steps of the first way that works, in the Gear page's order; then the auction house; else nil and why (a recipe's)
function ways(who, item, sold, text)
  local why = nil
  for _, w in ipairs(listed(who, text)) do
    local steps, no = way(who, item, w[2])
    if steps then return steps end
    why = why or no
  end
  if sold then return { auction(who, item) } end
  return nil, why or (text ~= "" and "it is for the other faction" or NONE)
end

-- Every way to an item for who, in the Gear page's order, the auction house last (#1581): { key = the way as the data has it,
-- kind, steps (nil: none), state, reason, text = why it has no steps, q = its quest, chance = its drop's }. nil: the item is
-- not in the data. An auction whose price or your purse is not known is `unsure`
function G.Ways(item, who)
  local text = data() and field(data().items, item)
  if not text then return nil end
  local sold, out = text:sub(1, 1) == "$", {}
  for _, l in ipairs(listed(who, sold and text:sub(2) or text)) do
    local x = l[2]
    local steps, why, reason = way(who, item, x)
    if not (steps or reason) then reason = shut("noway", why) end
    out[#out + 1] = { key = x, kind = l[1], steps = steps and number(steps), text = not steps and why or nil, reason = reason,
      state = reason and reason.state or "open", q = tonumber(x:match("^Q(%d+)")), chance = tonumber(x:match("^D%d+%.%d+%.(%d+)$")) }
  end
  if sold then
    local price, gold = who.price and who.price(item), who.gold
    local short = price and gold and gold < price and { why = "gold", state = "waits", need = price, have = gold } or nil
    out[#out + 1] = { key = "ah", kind = "ah", steps = { auction(who, item) }, reason = short, state = short and "waits" or "open",
      unsure = not (price and gold) or nil }
  end
  return out
end

-- How good a way is before its price: open, waits with steps to do, an auction nobody knows the price of; nil: nothing to do
function G.Class(w)
  return w.steps and w.state ~= "shut" and (w.unsure and 3 or w.state == "open" and 1 or 2) or nil
end

-- The way of a list nobody priced: the best class, in it `kind`'s first, then as listed
function G.Pick(list, kind)
  local best, at
  for _, w in ipairs(list) do
    local c = G.Class(w)
    c = c and c - (w.kind == kind and 0.5 or 0)
    if c and (not at or c < at) then best, at = w, c end
  end
  return best
end

-- One plan for one item, or nil and why. who: { side = "A" or "H", race, class (bits), level, profs = { name = rank }, reps =
-- { [faction] = points }, done(quest), have(item), knows(spell), shut(quest), price(item), gold }, each but side left out when it
-- is not known. opts: name, kind (quest, dungeon, raid, craft, reputation, vendor: the source to take when it has steps).
function G.Make(item, who, opts)
  item = tonumber(item)
  if not data() then return nil, "the plan data is not installed" end
  local list, kind, w = item and G.Ways(item, who), opts and opts.kind, nil
  if not list then return nil, NONE end
  for _, x in ipairs(list) do if not w and x.kind == kind and G.Class(x) then w = x end end
  w = w or G.Pick(list)
  if not w then
    for _, x in ipairs(list) do if x.text then return nil, x.text end end
    return nil, field(data().items, item) ~= "" and "it is for the other faction" or NONE
  end
  local name = opts and opts.name or "item " .. item
  return { v = 1, name = "Get " .. name, order = "router", goal = { t = "item", item = item, name = name }, steps = w.steps }
end

-- The plan of a DR.ClassPlans row (ui/ClassPlans.lua)
function G.Chain(row, done)
  local steps = G.Line(row.q, row.side, done)
  if not steps or #steps == 0 then return nil, "every quest of it is done" end
  return { v = 1, name = row.name, order = "router", goal = { t = "quest", q = row.q }, steps = steps }
end
