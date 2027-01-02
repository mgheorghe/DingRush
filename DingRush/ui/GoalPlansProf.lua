-- Goal plans, part 2 (#1239): the family `prof`: each profession you have to 300, along the path the Professions page
-- shows (Craft:Advise, no second planner), and the specialisations. Its goals are your skill and the quest.
local _, DR = ...
local Goals, PC, Craft, Nav, Plans = DR.Goals, DR.PlanCode, DR.Craft, DR.Nav, DR.Plans

local format, tonumber, type, ipairs, pairs, pcall = string.format, tonumber, type, ipairs, pairs, pcall
local min, max, ceil, concat = math.min, math.max, math.ceil, table.concat
local TOP = 300 -- the last rank here (Craft.NEXT_RANK ends at Artisan)
local HINT = 90 -- characters of a hint (the bar of #1227)
local MODE = { Mining = "mining", Herbalism = "herbalism", ["Herb Gathering"] = "herbalism", Skinning = "skinning" } -- /dr profession

local function skill(name, rank, cap) return { t = "skill", prof = name, rank = rank, cap = cap } end
local function at(e, s) if s and s.map and s.x and s.y then e.map, e.x, e.y = s.map, s.x, s.y end return e end

-- The next rank: { step }, or why not yet; nil when there is none. A trainer teaches it, else a book or a quest does
local function rankStep(p, ahead, level)
  local nr = Craft.NEXT_RANK[p.max]
  if not nr then return nil end
  local gate = Craft.RankGate(p, level)
  if gate and gate.gated then return nil, Craft.GateText(gate) end
  local e = { t = "train", prof = p.name, name = nr[1] .. " " .. p.name, till = skill(p.name, 1, p.max + 75) }
  local rs = Craft.RankSource(p.name, p.max)
  local rt = not rs and Craft.RankTrainer(p, ahead, level)
  local pick = rs and Craft.RankPick(rs, level) or rt and rt.pick
  local s = pick and pick.src
  if rs and rs.level and level < rs.level then return nil, format("%s needs level %d", nr[1], rs.level) end
  if rs and rs.quest then return { t = "quest", q = rs.quest, hint = format("It teaches %s %s", nr[1], p.name) } end
  if rs and rs.item then
    return s and at({ t = "buy", item = rs.item, n = 1, npc = s.npc, till = e.till, hint = "Read the book to learn " .. nr[1] }, s)
      or nil, "no seller of its book is known"
  end
  if not s then return nil, "no trainer of the next rank is known" end
  e.npc, e.hint = s.npc, s.name and "At " .. s.name or nil
  return at(e, s)
end

-- "Mats: 40 Iron Bar, 20 Heavy Stone"
local function mats(c, n)
  local t = {}
  for item, k in pairs(c.reagents or {}) do t[#t + 1] = format("%d %s", ceil(k * n), Craft.ItemName(item)) end
  table.sort(t)
  local s = "Mats: " .. concat(t, ", ")
  while #s > HINT and #t > 1 do t[#t] = nil; s = "Mats: " .. concat(t, ", ") .. " ..." end
  return #t > 0 and #s <= HINT and s or nil
end

-- A segment of the path as steps: learn the recipe, then craft it to its skill
local function segment(out, p, st)
  local c = st.c
  local n = max(1, ceil(tonumber(st.expected) or 1))
  local e = type(c.entry) == "table" and c.entry or {}
  local product = tonumber(c.product) or tonumber(e.item)
  local name = c.name or product and Craft.ItemName(product) or "the recipe"
  local s = not c.learned and type(c.src) == "table" and c.src.pick and c.src.pick.src
  if s and c.src.kind == "trainer" then
    out[#out + 1] = at({ t = "train", prof = p.name, npc = s.npc, name = name, hint = s.name and "At " .. s.name or nil }, s)
  elseif s and tonumber(e.recipe) then
    out[#out + 1] = at({ t = "buy", item = tonumber(e.recipe), n = 1, npc = s.npc, hint = "Learn it: " .. name }, s)
  end
  out[#out + 1] = { t = "craft", item = product, n = n, prof = p.name, name = name, till = skill(p.name, st.to), hint = mats(c, n) }
end

-- Gathering: the profession mode leads node to node; the best place of this zone, when it is known, is the step's spot
local function gather(p, adv)
  local e = { t = "grind", name = p.name, till = skill(p.name, p.max) }
  local w = type(adv) == "table" and type(adv.where) == "table" and adv.where
  if MODE[p.name] then e.hint = format("/dr profession %s leads you from node to node", MODE[p.name])
  elseif type(adv) == "table" and type(adv.text) == "string" and #adv.text <= HINT then e.hint = adv.text end
  local b = w and type(w.best) == "table" and w.best
  return at(e, b and { map = w.map, x = b.x, y = b.y })
end

-- Profession p's steps from now: to its cap, the next rank where it can be learned. top: only to that skill (#1583). -> payload, or nil and why
local function make(p, top)
  top = top or TOP
  local level = tonumber(Nav.MyLevel()) or 0
  local UI, side = DR.UI, Nav.route and Nav.route.side
  local ahead = UI and UI.ProfAhead and UI.ProfAhead(Nav, p)
  local ok, adv = pcall(Craft.Advise, Craft, p, side, ahead, level, true)
  adv = ok and adv or nil
  local s1 = adv and type(adv.segments) == "table" and adv.segments[1]
  if not Craft._.GATHER[p.name] and p.rank < p.max and not (s1 and s1.from == p.rank) and not (adv and adv.kind == "noscan") then
    ok, adv = pcall(Craft.Compute, Craft, p, side, ahead, level) -- (its job has not come to this rank yet: made now, once)
    adv = ok and adv or nil
  end
  local steps = {}
  local rank, why = nil, nil
  if top > p.max or top == TOP then rank, why = rankStep(p, ahead, level) end
  if top > p.max and not rank then return nil, why end
  local due = rank and p.rank >= (Craft.NEXT_RANK[p.max] or { 0, TOP })[2]
  if due then steps[1] = rank end
  if p.rank < p.max then
    if Craft._.GATHER[p.name] then
      steps[#steps + 1] = gather(p, adv)
      steps[#steps].till.rank = min(p.max, top)
    else
      if adv and adv.kind == "noscan" then return nil, adv.text end
      for _, st in ipairs(adv and adv.segments or {}) do
        if st.to > top and st.from < top then -- (the part of it that is asked for)
          local cut = {}
          for k, x in pairs(st) do cut[k] = x end
          cut.to, cut.expected = top, (tonumber(st.expected) or 1) * (top - st.from) / (st.to - st.from)
          st = cut
        end
        if st.from < top then segment(steps, p, st) end
      end
    end
  end
  if rank and not due then steps[#steps + 1] = rank end
  if #steps == 0 then return nil, why or type(adv) == "table" and adv.text or "no step gives skill now" end
  for i = 2, #steps do steps[i].after = { i - 1 } end -- (each needs the skill the one before it gives, #1335)
  return { v = PC.VERSION, name = format("%s to %d", p.name, top), order = "router", goal = skill(p.name, top), steps = steps }
end
Goals.ProfPlan = make

Goals.extra.prof = function(p) return (Craft.ProfRank(p.prof) or 0) >= p.skill end

Plans.AddFamily("prof", "Professions", "The ones you have. While you level, a tick makes one a goal of leveling. Go now runs its steps.", function(faction)
  local out = {}
  local level = tonumber(Nav.MyLevel()) or 0
  for _, p in ipairs(Craft.MyProfessions()) do
    if (Craft.NEXT_RANK[p.max] or p.max == TOP) and p.rank < TOP and not Craft.Quiet(p.name) then
      local gate = p.rank >= p.max and Craft.RankGate(p, level)
      local shut = type(gate) == "table" and gate.gated
      out[#out + 1] = { id = (p.name:lower():gsub("%s+", "-")), name = format("%s to %d", p.name, TOP),
        prof = p.name, detail = format("%d of %d now", p.rank, min(p.max, TOP)), available = not shut,
        why = shut and Craft.GateText(gate) .. "." or nil, make = function() return make(p) end }
    end
  end
  for _, e in ipairs(Goals.Curated("prof", faction)) do out[#out + 1] = e end
  return out
end)
