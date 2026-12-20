-- Craft, part 4/8 (#153): where a recipe comes from, when the route gets there (trainers, vendors).
local _, DR = ...
local Craft = DR.Craft
local floor, min, huge = math.floor, math.min, math.huge
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
-- #153: the earlier parts' locals (Craft._)
local K = Craft.K
local DOT = Craft._.DOT
local LINE, num = Craft._.LINE, Craft._.num
local NF, money, itemName, myFaction = Craft._.NF, Craft._.money, Craft._.itemName, Craft._.myFaction
local forMe, recordedMerchants, mapName = Craft._.forMe, Craft._.recordedMerchants, Craft._.mapName
local yardsTo, Pause = Craft._.yardsTo, Craft._.Pause
-- Where a recipe comes from, and when the route gets there. #177: inside one build that asks many times (Gear:Goals: every candidate item), Craft.scope is set and the walk
-- (each step with the quests and minutes before it) is made once; each call then only tests pred on it. #183: a MAIL step is done when the bank alt's list is empty, never built
-- from here: that build asked Craft:KeepFor -> Advise -> Gear:CraftGoalFor -> Gear:Goals again, the loop to "C stack overflow". The AH stop and the alt's mailbox stop read only their items' bag counts.
local function walkDone(Nav, s, cur, j)
  local M = DR.Market
  if s.type == "AH" then
    return M and M.StopDone and M.StopDone(s, cur and Nav.flags or nil) or false
  end
  if s.type == "MAIL" then
    if cur and type(Nav.flags) == "table" and Nav.flags.mailed then return true end
    if type(s.take) == "table" then return M and M.StopDone and M.StopDone(s) or false end -- #248: the pick-up
    if type(s.alt) == "table" and M and M.StopDone then
      if not M.StopDone(s) then return false end
      if not s.alt.fold then return true end
    end
    local B = DR.Bank
    local c = type(B) == "table" and B.cand or nil
    return type(c) == "table" and type(c.list) == "table" and #c.list == 0
  end
  return Nav:Satisfied(s, cur, j)
end

local function routeWalk(Nav, n, steps, pause)
  local walk = {}
  local quests, minutes = 0, 0
  local myLevel = Nav.MyLevel and Nav.MyLevel() or 0
  for j = n.step, #steps do
    if pause then pause() end
    local s = steps[j]
    local cur = j == n.step
    walk[#walk + 1] = { s = s, cur = cur, quests = quests, minutes = minutes }
    local cond = type(s) == "table" and type(s.cond) == "table" and s.cond
    local skip = cond and tonumber(cond.minLevel) and myLevel < tonumber(cond.minLevel)
    if type(s) == "table" and not skip then
      local okS, sat = pcall(walkDone, Nav, s, cur, j)
      local okD, dead = pcall(Nav.Dead, Nav, s, j)
      if not ((okS and sat) or (okD and dead)) then
        if s.type == "ACCEPT" or s.type == "COMPLETE" or s.type == "TURNIN" then quests = quests + 1 end
        minutes = minutes + (tonumber(s.minutes) or 0)
      end
    end
  end
  return walk
end

-- new #108: a job's route walk (Craft.scope) made first, in slices (its own loop pauses: a job at its top, no pcall)
function Craft.JobWalk()
  local Nav = DR.Nav
  local n = DingRushLog and DingRushLog.nav
  local steps = Nav and Nav.route and Nav.steps
  local sc = Craft.scope
  if not (sc and n and type(steps) == "table" and n.step) then return end
  if sc.walk and sc.steps == steps and sc.step == n.step then return end
  local w = routeWalk(Nav, n, steps, function() Pause(0) end)
  sc = Craft.scope -- (the job's, put back after each slice)
  sc.walk, sc.steps, sc.step = w, steps, n.step
end

-- When the route reaches the first step matching pred: {current, quests, minutes, level, step}.
function Craft.RouteStop(pred)
  local Nav = DR.Nav
  local n = DingRushLog and DingRushLog.nav
  local steps = Nav and Nav.route and Nav.steps
  if not (n and type(steps) == "table" and n.step) then return nil end
  local sc = Craft.scope
  if sc then
    local w = sc.walk
    if not (w and sc.steps == steps and sc.step == n.step) then
      w = routeWalk(Nav, n, steps)
      sc.walk, sc.steps, sc.step = w, steps, n.step
    end
    for _, e in ipairs(w) do
      local s = e.s
      if type(s) == "table" and pred(s) then
        return { current = e.cur, quests = e.quests, minutes = e.minutes, level = tonumber(s.lvl), step = s }
      end
    end
    return nil
  end
  local quests, minutes = 0, 0
  local myLevel = Nav.MyLevel and Nav.MyLevel() or 0
  for j = n.step, #steps do
    local s = steps[j]
    local cur = j == n.step
    if type(s) == "table" and pred(s) then
      return { current = cur, quests = quests, minutes = minutes, level = tonumber(s.lvl), step = s }
    end
    local cond = type(s) == "table" and type(s.cond) == "table" and s.cond
    local skip = cond and tonumber(cond.minLevel) and myLevel < tonumber(cond.minLevel)
    if type(s) == "table" and not skip then
      local okS, sat = pcall(walkDone, Nav, s, cur, j)
      local okD, dead = pcall(Nav.Dead, Nav, s, j)
      if not ((okS and sat) or (okD and dead)) then
        if s.type == "ACCEPT" or s.type == "COMPLETE" or s.type == "TURNIN" then quests = quests + 1 end
        minutes = minutes + (tonumber(s.minutes) or 0)
      end
    end
  end
  return nil
end

-- "now", "at level 14", "in ~6 quests", "in ~12 min", "next"
function Craft.When(info, myLevel)
  if info.current or info.here then return "now" end
  local lvl = tonumber(info.level) and floor(info.level)
  if lvl and myLevel and lvl >= myLevel + 1 then return "at level " .. lvl end
  local q = tonumber(info.quests) or 0
  if q >= 1 then return format("in ~%d quest%s", q, q == 1 and "" or "s") end
  local m = floor((tonumber(info.minutes) or 0) + 0.5)
  if m >= 1 then return format("in ~%d min", m) end
  return "next"
end

local function trainerText(ahead, myLevel)
  if type(ahead) == "table" then
    local UI = DR.UI
    if UI and UI.TrainerPhrase then
      local ok, s = pcall(UI.TrainerPhrase, ahead, myLevel)
      if ok and type(s) == "string" then return s end
    end
    return "trainer " .. Craft.When(ahead, myLevel)
  end
  if ahead == false then return "no trainer stop on the route" end
  return "at a trainer"
end

-- #51: the profession's own word for a recipe item ("Pattern: Green Linen Bracers").
local WORD = { Tailoring = "Pattern", Leatherworking = "Pattern", Blacksmithing = "Plans", Enchanting = "Formula",
  Engineering = "Schematic", Alchemy = "Recipe", Cooking = "Recipe", ["First Aid"] = "Manual" }
function Craft.Word(prof) return WORD[prof] or "Recipe" end
local VERB = { Cooking = "cook", ["First Aid"] = "make" }
function Craft.Verb(prof) return VERB[prof] or "craft" end -- #54: "cook ×12 with what you carry"

-- #261: K.HERE_YD (standing at the source), K.SMALL_DETOUR; "on the way" is Fishing's K.ON_THE_WAY (the town stop's soft limit, #42)
local function fmtYd(d) return d >= 1000 and format("%.1f km", d / 1000) or format("%d yd", floor(d + 0.5)) end
local function travelSec(d)
  local N = DR.Nav
  if N and N.TravelSec then local ok, v = pcall(N.TravelSec, N, d); if ok and num(v) then return num(v) end end
  return d * 1.3 / 7
end

-- Trainers of a profession for your faction: {kind = "trainer", npc, name, map, x, y}. Naowh's
-- list (RecipeData[line].trainers), else QuestieDB's (Live's services index).
function Craft.Trainers(prof)
  local out, seen = {}, {}
  local ns = NF()
  local d = ns and type(ns.RecipeData) == "table" and LINE[prof] and ns.RecipeData[LINE[prof]]
  for _, t in ipairs(type(d) == "table" and type(d.trainers) == "table" and d.trainers or {}) do
    if type(t) == "table" and forMe(t[3]) and num(t[4]) and num(t[5]) then
      local npc = num(t[1])
      if npc then seen[npc] = true end
      out[#out + 1] = { kind = "trainer", npc = npc, name = t[2], map = num(t[4]), x = num(t[5]), y = num(t[6]) }
    end
  end
  local L = DR.Live
  if #out == 0 and L and type(L.services) == "table" and L.TrainerProfession then
    for map, list in pairs(L.services) do
      for _, n in ipairs(type(list) == "table" and list or {}) do
        if n.trainer and n.id and not seen[n.id] then
          local ok, tp = pcall(L.TrainerProfession, L, n.id)
          if ok and tp == prof then
            seen[n.id] = true
            out[#out + 1] = { kind = "trainer", npc = n.id, name = n.name, map = map, x = n.x, y = n.y }
          end
        end
      end
    end
  end
  return out
end

-- Every source of a Naowh entry e for your faction: {kind = "trainer" | "vendor" | "quest" |
-- "drop" | "world", npc, name, map, x, y, cost, limited, pct, level}.
function Craft.SourceList(e, prof)
  local out = {}
  if type(e) ~= "table" then return out end
  if e.source == "trainer" then -- #101: the trainers that teach it, not every trainer of the profession
    local list = Craft.TrainersFor and Craft.TrainersFor(prof, Craft.RecipeWant(e, prof)) or Craft.Trainers(prof)
    for _, t in ipairs(list) do out[#out + 1] = t end
  end
  local iw = num(e.recipe) and Craft.ItemWant and Craft.ItemWant(num(e.recipe)) or nil
  for _, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do
    if forMe(v[3]) and not (iw and Craft.Sells(num(v[1]), iw) == false) then -- #101: seen without it
      out[#out + 1] = { kind = "vendor", npc = num(v[1]), name = v[2], map = num(v[4]), x = num(v[5]), y = num(v[6]),
        cost = num(v[7]) }
    end
  end
  for _, v in ipairs(type(e.sellers) == "table" and e.sellers or {}) do
    if forMe(v[2]) then
      -- #148: a limited-stock seller comes with a name only: where it stands, from the services index
      local at = Craft.SellerAt and Craft.SellerAt(v[1])
      out[#out + 1] = { kind = "vendor", name = v[1], limited = true, cost = num(v[4]), npc = at and at.id,
        map = at and at.map, x = at and at.x, y = at and at.y }
    end
  end
  -- #54: merchants you opened that had it in stock (your faction: you could talk to them)
  local have = {}
  for _, s in ipairs(out) do if s.npc then have[s.npc] = true end end
  for _, m in ipairs(recordedMerchants(num(e.recipe))) do
    if m.npc and not have[m.npc] and m.map and m.x and m.y then
      out[#out + 1] = { kind = "vendor", npc = m.npc, name = m.name or "a merchant", map = m.map, x = m.x, y = m.y, cost = m.price }
    end
  end
  for _, q in ipairs(type(e.quests) == "table" and e.quests or {}) do
    if type(q) == "table" and forMe(q.side) then out[#out + 1] = { kind = "quest", name = q.name or q.id } end
  end
  for _, dr in ipairs(type(e.drops) == "table" and e.drops or {}) do out[#out + 1] = { kind = "drop", name = dr[1], pct = dr[5] } end
  for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do out[#out + 1] = { kind = "drop", name = b[1] } end
  if num(e.world) then out[#out + 1] = { kind = "world", level = num(e.world) } end
  return out
end

-- #148: where a seller known by name only stands: {id, name, map, x, y} from the services index (QuestieDB
-- spawns, every map), else SupplyData's NPCs; the spawn nearest you. nil when neither has it. Cached per name.
do
  local cache = {}
  function Craft.SellerAt(name)
    if type(name) ~= "string" or name == "" then return nil end
    local L = DR.Live
    local svc = L and type(L.services) == "table" and L.services or nil
    local c = cache[name]
    if c and c.svc == svc then return c.at end
    local list = {}
    for map, l in pairs(svc or {}) do
      for _, n in ipairs(type(l) == "table" and l or {}) do
        if n.name == name and n.x and n.y then list[#list + 1] = { id = n.id, name = n.name, map = map, x = n.x, y = n.y } end
      end
    end
    if #list == 0 then
      local npcs = type(DingRushSupplyData) == "table" and type(DingRushSupplyData.npcs) == "table" and DingRushSupplyData.npcs or {}
      for id, row in pairs(npcs) do
        if type(row) == "table" and row[1] == name then
          for k = 3, #row do
            local p = row[k]
            if type(p) == "table" and p[1] and p[2] and p[3] then list[#list + 1] = { id = id, name = name, map = p[1], x = p[2], y = p[3] } end
          end
        end
      end
    end
    local at, bd
    local Nv = DR.Nav
    local m, px, py = DR.Pos()
    for _, s in ipairs(list) do
      local d = (m and px and Nv and Nv.PointDistance) and Nv.PointDistance({ map = m, x = px, y = py }, s) or nil
      if not at or (d and (not bd or d < bd)) then at, bd = s, d end
    end
    cache[name] = { svc = svc, at = at }
    return at
  end
end

-- "Drake Lindgren, Elwynn Forest (Goldshire)": the NPC, its zone and the subzone when known.
function Craft.Place(s)
  local name = tostring(s and s.name or "?")
  local zone = s and s.map and mapName(s.map)
  if not zone then return name end
  local N, sub = DR.Nav, nil
  if N and N.SubzoneAt and s.x and s.y then
    local ok, v = pcall(N.SubzoneAt, s.map, s.x, s.y)
    if ok and type(v) == "string" and v ~= "" and v ~= zone then sub = v end
  end
  return format("%s, %s%s", name, zone, sub and (" (" .. sub .. ")") or "")
end

-- One source for chat and the hover: "vendor Sellandus, Stormwind City (2s)", "drop: Defias Enchanter (3%)".
function Craft.SourceText(s)
  local k = s.kind
  if k == "trainer" or k == "vendor" then
    local t = k .. " " .. (s.map and Craft.Place(s) or tostring(s.name or "?"))
    if s.limited then t = t .. " (limited stock)" end
    if (s.cost or 0) > 0 then t = t .. " (" .. money(s.cost) .. ")" end
    return t
  elseif k == "quest" then
    if s.map and s.qname then return format("quest %s: %s", tostring(s.qname), Craft.Place(s)) end
    return "quest " .. tostring(s.name)
  elseif k == "drop" then return "drop: " .. tostring(s.name) .. (s.pct and (" (" .. tostring(s.pct) .. "%)") or "")
  elseif k == "world" then return format("world drop (level %d)", s.level or 0) end
  return tostring(s.name or "?")
end

-- The positioned source nearest the route, and when you get there: {src, place, when, d, sec, route}. 1. the route's own stop for it (a BUY of the pattern, opts.item; the profession's
-- TRAIN stop, opts.ahead = Nav:TrainerStops()[prof]): "in ~6 quests", "at level 14", "now". 2. else the cheapest detour from the route ahead (Fishing's route stops, #46):
-- "here", "on the way (in ~4 quests)", "small detour (next)", else the distance. nil when nothing.
function Craft.PickSource(list, opts)
  opts = opts or {}
  local pos = {}
  for _, s in ipairs(list or {}) do if s.map and s.x and s.y then pos[#pos + 1] = s end end
  local stop
  if opts.item then stop = Craft.RouteStop(function(st) return st.type == "BUY" and tonumber(st.item) == opts.item end) end
  if not stop and type(opts.ahead) == "table" then stop = opts.ahead end
  -- #101: a route stop whose NPC was seen without it (opts.want) is no source
  local w = opts.want
  local stNpc = stop and type(stop.step) == "table" and tonumber(stop.step.npc)
  if stNpc and type(w) == "table" and Craft.Teaches then
    local has
    if w.rank or w.spell then has = Craft.Teaches(stNpc, w) else has = Craft.Sells(stNpc, w) end
    if has == false then stop = nil end
  end
  local st = stop and stop.step
  if type(st) == "table" then
    local pick
    for _, s in ipairs(pos) do if s.npc and s.npc == tonumber(st.npc) then pick = s end end
    if not pick and st.map and st.x and st.y then
      local N = DR.Nav
      local nm = st.npc and N and N.LiveCall and N.LiveCall("NpcName", tonumber(st.npc))
      local trainer = stop == opts.ahead
      pick = { kind = trainer and "trainer" or "vendor", npc = tonumber(st.npc), map = st.map, x = st.x, y = st.y,
        name = type(nm) == "string" and nm or (trainer and "the trainer" or "the vendor") }
    end
    if pick then
      return { src = pick, place = Craft.Place(pick), when = Craft.When(stop, opts.myLevel), route = true,
        d = yardsTo(pick.map, pick.x, pick.y), stop = stop }
    end
  end
  local here, stops = opts.here, opts.stops -- #54: callers that pick many sources pass them in
  if not here then
    local map, px, py = DR.Pos()
    here = map and px and py and { map = map, x = px, y = py } or nil
  end
  local F = DR.Fishing
  if not stops then
    stops = {}
    if here and F and F.RouteStops then
      local ok, v = pcall(F.RouteStops, F, here)
      if ok and type(v) == "table" then stops = v end
    end
  end
  local best, bestScore
  for _, s in ipairs(pos) do
    local d = yardsTo(s.map, s.x, s.y)
    local sec, at
    if d and d <= K.HERE_YD then sec = 0
    elseif here and F and F.DetourOf then
      local ok, a, b = pcall(F.DetourOf, s, here, stops)
      if ok then sec, at = num(a), b end
    end
    local score = sec or (d and travelSec(2 * d)) or huge
    if w and Craft.UnconfirmedSec then score = score + Craft.UnconfirmedSec(list, s) end -- #101: prefer a seen offer
    if not best or score < bestScore or (score == bestScore and (d or huge) < (best.d or huge)) then
      best, bestScore = { src = s, sec = sec, at = at, d = d }, score
    end
  end
  if not best then
    local s = (list or {})[1]
    if not s then return nil end
    return { src = s, place = tostring(s.name or "?"), when = s.limited and "limited stock" or nil }
  end
  best.place = Craft.Place(best.src)
  local okW, at = false, nil
  if best.at and F and F.When then okW, at = pcall(F.When, best.at) end
  at = okW and type(at) == "string" and at or nil
  if best.d and best.d <= K.HERE_YD then best.when = "here"
  elseif best.sec and at and best.sec <= DR.Fishing.K.ON_THE_WAY then best.when = "on the way (" .. at .. ")"
  elseif best.sec and at and best.sec <= K.SMALL_DETOUR then best.when = "small detour (" .. at .. ")"
  elseif best.d then best.when = fmtYd(best.d) .. " away" end
  return best
end

-- "Eldrin, Elwynn Forest · in ~6 quests": a pick's place and timing for the row.
function Craft.PickText(pick)
  if not pick then return "" end
  return pick.when and (pick.place .. DOT .. pick.when) or pick.place
end

-- #83: the secondary professions' higher ranks are not trainer visits. Expert comes from a book a vendor sells, Artisan from a quest (Naowh's RecipeData[line].ranks; this table
-- is the same data, for when Naowh isn't loaded). Keyed by the cap the rank gives; vendors {npc, name, faction, map, x, y, copper}, teachers {npc, name, faction, map, x, y}.
local SECONDARY_RANKS = {
  Fishing = {
    [225] = { skill = 125, item = 16083, vendors = { { 2626, "Old Man Heming", "AH", 1434, 27.4, 77, 10000 } } },
    [300] = { skill = 225, level = 35, quest = { A = 6607, H = 6607 }, questName = "Nat Pagle, Angler Extreme",
      teachers = { { 12919, "Nat Pagle", "AH", 1445, 58.4, 60 } } },
  },
  ["First Aid"] = {
    [225] = { skill = 125, item = 16084, vendors = { { 2805, "Deneb Walker", "A", 1417, 27, 58.8, 10000 },
      { 13476, "Balai Lok'Wein", "H", 1445, 36.4, 30.4, 10000 } } },
    [300] = { skill = 225, level = 35, quest = { A = 6624, H = 6622 }, questName = "Triage", teachers = {
      { 12939, "Doctor Gustaf VanHowzen", "A", 1445, 67.6, 48.8 }, { 12920, "Doctor Gregory Victor", "H", 1417, 73.4, 36.4 } } },
  },
  Cooking = {
    [225] = { skill = 125, item = 16072, vendors = { { 3955, "Shandrina", "A", 1440, 49.4, 67, 10000 },
      { 12033, "Wulan", "H", 1443, 26.2, 69.8, 10000 } } },
    [300] = { skill = 225, level = 35, quest = { A = 6610, H = 6610 }, questName = "Clamlette Surprise",
      teachers = { { 8125, "Dirge Quikcleave", "AH", 1446, 52.6, 28 } } },
  },
}
-- A town for the places the subzone lookup can't name.
local RANK_TOWN = { [2626] = "Booty Bay", [12939] = "Theramore", [12920] = "Hammerfall" }

-- The source of the rank after the cap `cap`, or nil when a trainer teaches it:
-- {kind = "book" | "quest", rank = "Expert", prof, cap = new cap, skill, level, price, item, quest, qname,
--  list = {positioned sources for your faction}}.
function Craft.RankSource(prof, cap)
  local nc = (num(cap) or 0) + 75
  if nc ~= 225 and nc ~= 300 then return nil end
  local e
  local ns = NF()
  local d = ns and type(ns.RecipeData) == "table" and LINE[prof] and ns.RecipeData[LINE[prof]]
  if type(d) == "table" and type(d.ranks) == "table" then
    for _, r in ipairs(d.ranks) do if type(r) == "table" and num(r.cap) == nc then e = r end end
    if e and not (e.item or e.quest or e.vendors or e.teachers) then return nil end -- a trainer teaches it
  end
  if not e then e = SECONDARY_RANKS[prof] and SECONDARY_RANKS[prof][nc] end
  if not e then return nil end
  local rs = { prof = prof, cap = nc, rank = nc == 225 and "Expert" or "Artisan", skill = num(e.skill) or (nc - 100),
    level = num(e.level), item = num(e.item), list = {} }
  local fb = SECONDARY_RANKS[prof] and SECONDARY_RANKS[prof][nc]
  local function pos(v) return num(v[4]) and num(v[5]) and num(v[6]) end
  if e.item or e.vendors then
    rs.kind = "book"
    local bw = rs.item and Craft.ItemWant and Craft.ItemWant(rs.item, format("%s %s (book)", rs.rank, prof), prof) or nil
    for _, v in ipairs(type(e.vendors) == "table" and e.vendors or (fb and fb.vendors) or {}) do
      if type(v) == "table" and forMe(v[3]) and pos(v) and not (bw and Craft.Sells(num(v[1]), bw) == false) then
        rs.list[#rs.list + 1] = { kind = "vendor", npc = num(v[1]), name = v[2], map = num(v[4]), x = num(v[5]), y = num(v[6]),
          cost = num(v[7]) }
        rs.price = rs.price and min(rs.price, num(v[7]) or rs.price) or num(v[7])
      end
    end
  else
    rs.kind = "quest"
    local q = e.quest
    rs.quest = type(q) == "table" and num(myFaction() == "H" and q.H or q.A) or num(q)
    rs.qname = e.questName or (fb and fb.questName) or "the quest"
    for _, v in ipairs(type(e.teachers) == "table" and e.teachers or (fb and fb.teachers) or {}) do
      if type(v) == "table" and forMe(v[3]) and pos(v) then
        rs.list[#rs.list + 1] = { kind = "quest", npc = num(v[1]), name = v[2], map = num(v[4]), x = num(v[5]), y = num(v[6]),
          quest = rs.quest, qname = rs.qname }
      end
    end
  end
  return rs
end

-- "Old Man Heming, Booty Bay": the NPC and the subzone, else the town above, else the zone.
local function rankPlace(s)
  local name = tostring(s.name or "?")
  local N, sub = DR.Nav, nil
  if N and N.SubzoneAt and s.map and s.x and s.y then
    local ok, v = pcall(N.SubzoneAt, s.map, s.x, s.y)
    if ok and type(v) == "string" and v ~= "" then sub = v end
  end
  sub = sub or RANK_TOWN[s.npc] or (s.map and mapName(s.map))
  return sub and (name .. ", " .. sub) or name
end

local function goldText(c)
  c = num(c)
  if not c then return nil end
  if c >= 10000 and c % 10000 == 0 then return format("%dg", c / 10000) end
  return money(c)
end

-- The pick for the rank's sources, and whether the route passes them: here, or a small detour at most.
function Craft.RankPick(rs, myLevel)
  if type(rs) ~= "table" or #rs.list == 0 then return nil, false end
  local pick = Craft.PickSource(rs.list, { myLevel = myLevel })
  if not pick then return nil, false end
  local near = pick.route or (pick.d and pick.d <= K.HERE_YD) or (pick.sec and pick.sec <= K.SMALL_DETOUR) or false
  return pick, near and true or false
end

-- The row's text: "Buy Expert Fishing (book) from Old Man Heming, Booty Bay · 1g",
-- "Quest: Nat Pagle, Angler Extreme (Dustwallow Marsh) at 225".
function Craft.RankText(rs, pick, myLevel)
  local s = pick and pick.src or rs.list[1]
  if rs.kind == "book" then
    local t = format("Buy %s %s (book)", rs.rank, rs.prof)
    if s then t = t .. " from " .. rankPlace(s) end
    local g = goldText(rs.price)
    return g and (t .. DOT .. g) or t
  end
  local zone = s and s.map and mapName(s.map)
  local t = format("Quest: %s%s at %d", rs.qname, zone and (" (" .. zone .. ")") or "", rs.skill)
  if rs.level and myLevel and myLevel < rs.level then t = t .. format(" (from level %d)", rs.level) end
  return t
end

-- The hover: "Expert: book from Old Man Heming, Booty Bay · on the route (small detour ...)" or "not on the route".
function Craft.RankHover(rs, pick, near)
  local s = pick and pick.src or rs.list[1]
  local where = s and rankPlace(s) or "no known position"
  local t
  if rs.kind == "book" then
    local g = goldText(rs.price)
    t = format("%s: book from %s%s", rs.rank, where, g and (" (" .. g .. ")") or "")
  else
    t = format("%s: quest %s, from %s", rs.rank, rs.qname, where)
  end
  t = t .. DOT .. ((near and pick and pick.when) and format("on the route (%s)", pick.when) or "not on the route")
  return t .. format(DOT .. "needs %s %d", rs.prof, rs.skill)
end

-- #54: what a minute of your time is worth in copper: DingRushDB.settings.copperPerMin, else
-- TIME_VALUE_25 at level 25, doubling every 10 levels (71c at 20, 1s 41c at 30, 2s 83c at 40): Value.CopperPerMin.
function Craft.CopperPerMin(myLevel)
  return DR.Value.CopperPerMin(myLevel)
end

-- Where you stand and the route stops ahead (Fishing's), once per caller.
local function routeStops()
  local map, px, py = DR.Pos()
  local here = map and px and py and { map = map, x = px, y = py } or nil
  local F, stops = DR.Fishing, {}
  if here and F and F.RouteStops then
    local ok, v = pcall(F.RouteStops, F, here)
    if ok and type(v) == "table" then stops = v end
  end
  return here, stops
end

local function stopSoon(st)
  if type(st) ~= "table" then return false end
  if st.current or st.here then return true end
  return (num(st.minutes) or 0) * 60 <= K.SOON_ROUTE_SEC and (num(st.quests) or 0) <= K.SOON_QUESTS
end

-- #54: where an unlearned recipe comes from and the time it takes: {kind = "trainer" | "vendor", pick (Craft.PickSource), sec (detour: 0 at the source or on the route's own stop,
-- the least detour from the route ahead, else the round trip, at most FAR_SEC), soon}. soon: a trainer of your rank (opts.max), or a vendor within SOON_YD, a detour of SOON_DETOUR s
-- before a stop within SOON_ROUTE_SEC, or the route's own BUY stop within that. nil: learned, or a drop/quest. opts = {ahead, myLevel, max, here, stops}.
local recipeSource
-- #1023: kept per recipe entry while what it reads holds (Craft.SrcMarks: recipe scans and offers, the route and its step,
-- quests, bags, zone, level, where you stand); 3 KB a call, about 95 calls a skill-up before. Shared: never change it.
local srcMemo = setmetatable({}, { __mode = "k" })
local MARKS = 10
function Craft.SrcMarks(into)
  local G = DR.Gen or {}
  local map, px, py = DR.Pos()
  into[1], into[2], into[3], into[4], into[5] = Craft.gen, Craft.StepGen(), G.quest, G.bag, G.zone
  into[6], into[7], into[8], into[9], into[10] = G.level, G.equip, map, px, py
  return into
end
local marks = {}
function Craft.RecipeSource(r, prof, opts)
  local e = type(r) == "table" and r.entry
  if type(e) ~= "table" or r.learned then return nil end
  opts = opts or {}
  if Craft.MEMO.off then return recipeSource(r, e, prof, opts) end
  Craft.SrcMarks(marks)
  local m = srcMemo[e]
  if m and m.prof == prof and m.skill == r.skill and m.max == opts.max and m.lvl == opts.myLevel
    and Craft.Memo.Same(m.ahead, opts.ahead) then
    local same = true
    for i = 1, MARKS do if m[i] ~= marks[i] then same = false; break end end
    if same then return m.info end
  end
  local info = recipeSource(r, e, prof, opts)
  m = m or {}
  for i = 1, MARKS do m[i] = marks[i] end
  m.prof, m.skill, m.max, m.lvl, m.info = prof, r.skill, opts.max, opts.myLevel, info
  m.ahead = type(opts.ahead) == "table" and Craft.Memo.Copy(opts.ahead) or opts.ahead
  srcMemo[e] = m
  return info
end
function recipeSource(r, e, prof, opts)
  local pick
  if e.source == "trainer" then
    local want = Craft.RecipeWant(r, prof) -- #101: the trainers that teach it, a seen offer first
    pick = Craft.PickSource(Craft.TrainersFor(prof, want), { ahead = opts.ahead, myLevel = opts.myLevel, here = opts.here,
      stops = opts.stops, want = want })
  elseif e.source == "vendor" then
    local list = {}
    for _, s in ipairs(Craft.SourceList(e, prof)) do if s.kind == "vendor" then list[#list + 1] = s end end
    pick = Craft.PickSource(list, { item = num(e.recipe), myLevel = opts.myLevel, here = opts.here, stops = opts.stops })
  else
    return nil
  end
  local sec
  if pick and pick.route then sec = 0
  elseif pick and pick.d and pick.d <= K.HERE_YD then sec = 0
  elseif pick and pick.sec then sec = pick.sec
  elseif pick and pick.d then sec = travelSec(2 * pick.d)
  else sec = K.FAR_SEC end
  local info = { kind = e.source, pick = pick, sec = min(sec, K.FAR_SEC) }
  if e.source == "trainer" then
    info.soon = (r.skill or 0) <= (num(opts.max) or huge)
  elseif pick then
    if pick.route then info.soon = stopSoon(pick.stop)
    else
      info.soon = (pick.d ~= nil and pick.d <= K.SOON_YD) or (pick.sec ~= nil and pick.sec <= K.SOON_DETOUR
        and (not pick.at or (num(pick.at.t) or 0) <= K.SOON_ROUTE_SEC)) or false
    end
  else
    info.soon = false
  end
  return info
end

-- One line per source of r: "vendor Sellandus (Stormwind City)", "drop: Defias Enchanter", ...
function Craft.Sources(r)
  local e, out = r.entry, {}
  if not e then return out end
  if e.source == "trainer" then out[#out + 1] = "trainer" .. ((num(e.cost) or 0) > 0 and (" (" .. money(e.cost) .. ")") or "") end
  for i, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do
    if i > 3 then break end
    if forMe(v[3]) then out[#out + 1] = format("vendor %s (%s)", tostring(v[2]), mapName(v[4]) or "?") end
  end
  for _, v in ipairs(type(e.sellers) == "table" and e.sellers or {}) do
    if forMe(v[2]) then out[#out + 1] = format("vendor %s (limited)", tostring(v[1])) end
  end
  for _, q in ipairs(type(e.quests) == "table" and e.quests or {}) do
    if type(q) == "table" and forMe(q.side) then out[#out + 1] = format("quest %s", tostring(q.name or q.id)) end
  end
  for i, d in ipairs(type(e.drops) == "table" and e.drops or {}) do
    if i > 2 then break end
    out[#out + 1] = format("drop: %s (%s%%)", tostring(d[1]), tostring(d[5] or "?"))
  end
  for i, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
    if i > 2 then break end
    out[#out + 1] = format("drop: %s", tostring(b[1]))
  end
  if num(e.world) then out[#out + 1] = format("world drop (level %d)", num(e.world)) end
  return out
end

local function recipeName(r)
  if r.name then return r.name end
  local n = itemName(r.product)
  if not n and r.id and C_Spell and C_Spell.GetSpellName then
    local ok, v = pcall(C_Spell.GetSpellName, r.id)
    if ok and type(v) == "string" and v ~= "" then n = v end
  end
  return n or ("recipe " .. tostring(r.id))
end
-- "Pattern: Red Linen Robe": the recipe item's own name, else the profession's word and the recipe.
local function patternName(r, prof)
  local item = r.entry and r.entry.recipe
  local n = item and itemName(item)
  if n and n:find(":", 1, true) then return n end
  return Craft.Word(prof) .. ": " .. recipeName(r)
end

-- #153: the locals the later parts use (Craft._)
Craft._.trainerText, Craft._.fmtYd, Craft._.routeStops = trainerText, fmtYd, routeStops
Craft._.recipeName, Craft._.patternName = recipeName, patternName
