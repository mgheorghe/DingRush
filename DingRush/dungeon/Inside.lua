-- Dungeon, part 4/5 (#153): inside, the gear card (#175), gear sets, a wing's creatures, the HUD.
local _, DR = ...
local D = DR.Dungeon
local floor, max = math.floor, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tconcat, tsort = table.concat, table.sort
-- #153: the earlier parts' locals (D._)
local DOT, say, num, myLevel, classFile, fmtGain = D._.DOT, D._.say, D._.num, D._.myLevel, D._.classFile, D._.fmtGain
local slotLabel, invType, equippedSet, owned = D._.slotLabel, D._.invType, D._.equippedSet, D._.owned
local armorOf, questDone, questInLog = D._.armorOf, D._.questDone, D._.questInLog
-- Inside
-- The dungeon you're in (an entry of the list), or nil.
function D:Here()
  if not (IsInInstance and IsInInstance()) then return nil end
  local ok, name, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
  if not ok then return nil end
  id, name = num(id), DR.Plain(name)
  local d = D.Data()
  if not d then return nil end
  local mode = self:Active()
  if mode and id and tonumber(mode.instance) == id then return mode end
  -- new #105: an instance with several wings (Scarlet Monastery): the wing of the run in progress (D.free, told by
  -- its bosses), else the first
  local first
  for _, e in ipairs(d.list) do
    if id and tonumber(e.instance) == id then
      if D.free and D.free.key == e.key then return e end
      first = first or e
    end
  end
  if first then return first end
  if type(name) == "string" then return D.Find(name) end
  return nil
end

-- The run in progress: dungeon mode's (DingRushLog.dungeon.run), else D.free (this session), so the boss
-- advice follows the kills without dungeon mode too.
local function run()
  local s = D:State()
  if not s then return D.free, nil end
  s.run = type(s.run) == "table" and s.run or nil
  return s.run, s
end

function D:Killed(npc)
  npc = tonumber(npc)
  local r = run()
  if r and npc then r.killed = r.killed or {}; r.killed[npc] = true end
end

-- A quest boss counts as down once its quest objectives are done.
local function questBossDown(b)
  local N = DR.Nav
  for _, q in ipairs(type(b.quests) == "table" and b.quests or {}) do
    if questInLog(q) and N and N.ObjectivesDone and N.ObjectivesDone(q) then return true end
  end
  return false
end

local function needsBoss(b)
  for _, q in ipairs(type(b.quests) == "table" and b.quests or {}) do
    if questInLog(q) then return q end
  end
  return nil
end

-- The index of the last plain boss you killed (0 when none): the ones before it that are still alive were skipped.
function D.LastDown(list, killed)
  local from = 0
  for i, b in ipairs(list) do
    if not b.trash and not b.rare and not b.optional and b.npc and killed[b.npc] then from = i end
  end
  return from
end

-- The next boss in kill order that isn't down: required bosses, plus optional ones a quest in your log needs.
function D:NextBoss(e)
  e = e or self:Here() or self:Active()
  if not e then return nil end
  local killed = D.RunKilled(e)
  local list = type(e.bosses) == "table" and e.bosses or {}
  -- new #115: a later boss down means the ones before it were skipped (a fast group), unless a quest of yours
  -- still needs them
  local from = D.LastDown(list, killed)
  for i, b in ipairs(list) do
    if not b.trash and not b.rare and (not b.optional or needsBoss(b)) and not (b.npc and killed[b.npc])
      and not questBossDown(b) and (i > from or needsBoss(b)) then
      return b, i
    end
  end
  return nil
end

-- The run's kills for dungeon e ([npc] = true), the set D:NextBoss reads (#783: the map window and the Live line).
function D.RunKilled(e)
  local r = run()
  return (r and type(e) == "table" and (r.key == nil or r.key == e.key) and r.killed) or {}
end

-- Inside the current DUNGEON step's dungeon, NOW is the first quest you will finish there, in kill order (#43).
-- D.QuestRank(e, q) -> rank, boss: the last boss that lists q or owns its objective mobs; else just before the boss nearest its spawns (i - 0.5); nil unknown.
-- D.InsideQuests(s) -> nil unless s is the run you are in; else {key, e, open = {{q, name, rank, boss, step, j}}, had}, in finish order; had: none left to pick up.
do
  local function has(list, q)
    for _, x in ipairs(type(list) == "table" and list or {}) do if tonumber(x) == q then return true end end
    return false
  end
  local function spawnsIn(id, area)
    local db = _G.NpcDB
    if not (id and area and type(db) == "table" and type(db.Get) == "function") then return nil end
    local ok, sp = pcall(db.Get, id, "spawns")
    local t = ok and type(sp) == "table" and sp[area] or nil
    return type(t) == "table" and #t > 0 and t or nil
  end
  local seen = {} -- [key] = {[q] = true}: quests seen open inside this session
  D.insideSeen = seen

  function D.StepKey(s)
    if type(s) ~= "table" or s.type ~= "DUNGEON" then return nil end
    if s.dprep or s.key then return s.dprep or s.key end
    local e = s.name and D.Find(s.name)
    return e and e.key or nil
  end

  function D.QuestRank(e, q)
    q = tonumber(q)
    local bosses = type(e) == "table" and type(e.bosses) == "table" and e.bosses or {}
    if not q or #bosses == 0 then return nil end
    local npcs, any = {}, false
    local Lv = DR.Live
    if Lv and Lv.QuestSources then
      local ok, list = pcall(Lv.QuestSources, Lv, q)
      for _, o in ipairs(ok and type(list) == "table" and list or {}) do
        for _, id in ipairs(type(o.npcs) == "table" and o.npcs or {}) do
          id = tonumber(id)
          if id then npcs[id], any = true, true end
        end
      end
    end
    local rank, boss
    for i, b in ipairs(bosses) do
      if has(b.quests, q) or (b.npc and npcs[tonumber(b.npc)]) then rank, boss = i, b end
    end
    if rank then return rank, boss end
    local area = tonumber(e.area)
    if not (any and area) then return nil end
    local best, bi
    for id in pairs(npcs) do
      for _, p in ipairs(spawnsIn(id, area) or {}) do
        for i, b in ipairs(bosses) do
          for _, bp in ipairs(spawnsIn(tonumber(b.npc), area) or {}) do
            local px, py, bx, by = tonumber(p[1]), tonumber(p[2]), tonumber(bp[1]), tonumber(bp[2])
            if px and py and bx and by then
              local d = (px - bx) ^ 2 + (py - by) ^ 2
              if not best or d < best then best, bi = d, i end
            end
          end
        end
      end
    end
    if bi then return bi - 0.5, nil end
    return nil
  end

  function D.InsideQuests(s)
    local key = D.StepKey(s)
    if not key then return nil end
    local here = D:Here()
    if not (here and here.key == key) then return nil end
    local e = D.Entry(key) or here
    local N = DR.Nav
    local cand, order = {}, {}
    local RP = DR.Replan
    local function add(q)
      q = tonumber(q)
      if q and not cand[q] then
        cand[q] = true -- #789: a quest whose work and ender are all outdoors is no work in here
        if not (RP and RP.QuestOutside and RP.QuestOutside(q)) then order[#order + 1] = q end
      end
    end
    for _, q in ipairs(type(s.quests) == "table" and s.quests or {}) do add(q) end
    for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
      for _, q in ipairs(type(b.quests) == "table" and b.quests or {}) do if questInLog(q) then add(q) end end
    end
    local okL, extra = pcall(D.LogQuestsFor, key)
    for _, q in ipairs(okL and type(extra) == "table" and extra or {}) do add(q) end
    seen[key] = seen[key] or {}
    local mine = seen[key]
    -- each quest's first step on the route after NOW (its route order) and its COMPLETE step there
    local n = DingRushLog and DingRushLog.nav
    local steps = N and type(N.steps) == "table" and N.steps or {}
    local pos, comp = {}, {}
    for j = ((n and tonumber(n.step)) or 0) + 1, #steps do
      local st = steps[j]
      local q = type(st) == "table" and tonumber(st.q)
      if q and cand[q] then
        pos[q] = pos[q] or j
        if st.type == "COMPLETE" and not comp[q] then comp[q] = { st, j } end
      end
    end
    local open, took, toTake = {}, false, false
    for idx, q in ipairs(order) do
      local objDone = N and N.ObjectivesDone and N.ObjectivesDone(q)
      local inLog, turned = questInLog(q), questDone(q)
      if inLog or turned then took = true else toTake = true end
      if inLog and not objDone and not turned then
        mine[q] = true
        local rank, boss = D.QuestRank(e, q)
        local c = comp[q]
        open[#open + 1] = { q = q, name = (c and c[1].name) or (N and N.QuestName and N.QuestName(q)) or ("quest " .. q),
          rank = rank, boss = boss, step = c and c[1] or nil, j = c and c[2] or nil, pos = pos[q], idx = idx }
      end
    end
    local huge = math.huge
    tsort(open, function(a, b)
      local ra, rb = a.rank or huge, b.rank or huge
      if ra ~= rb then return ra < rb end
      local pa, pb = a.pos or huge, b.pos or huge
      if pa ~= pb then return pa < pb end
      return a.idx < b.idx
    end)
    -- a quest of the run still to pick up (not in your log): the block stays NOW once the rest is done
    return { key = key, e = e, open = open, had = (took or next(mine) ~= nil) and not toTake }
  end
end

-- Per item of a boss: {item, name, chance, roll, why, up, et} (#175: et, the roll etiquette's verdict)
-- #845: inside a tile build (D.Memo, D.scope set) the advice is the kept one (D.Advised). lazy: only what is kept;
-- out.pending counts the items left out, whose advice D.AdviceWarm makes over the next frames.
function D.BossLoot(b, lazy)
  local out = {}
  local keep = D.scope ~= nil
  for _, l in ipairs(type(b) == "table" and type(b.loot) == "table" and b.loot or {}) do
    local item, ch = tonumber(l[1]), tonumber(l[2]) or 0
    if item then
      local a = keep and D.Advised(item, lazy) or nil
      if a then
        out[#out + 1] = { item = item, name = D.ItemName(item), chance = ch, roll = a.roll, why = a.why, up = a.up, et = a.et }
      elseif keep and lazy then
        out.pending = (out.pending or 0) + 1
      else
        local roll, why, up, et = D.RollAdvice(item)
        out[#out + 1] = { item = item, name = D.ItemName(item), chance = ch, roll = roll, why = why, up = up, et = et }
      end
    end
  end
  return out
end

-- #175: an item's hover line: "Spidertank Oilrag (40%): Greed: ..."; a 0 % (unknown) chance is left out.
function D.LootLine(l)
  local et = l.et
  local say = et and et.why and (et.why .. (et.more and (" " .. et.more) or "")) or tostring(l.why or "")
  local pct = floor((tonumber(l.chance) or 0) + 0.5)
  if pct > 0 then return format("%s (%d%%): %s", tostring(l.name), pct, say) end
  return format("%s: %s", tostring(l.name), say)
end

local function bossLine(e, b)
  local loot = D.BossLoot(b)
  local need = {}
  for _, l in ipairs(loot) do if l.roll == "NEED" then need[#need + 1] = l end end
  tsort(need, function(a, c) return (a.up and a.up.gain or 0) > (c.up and c.up.gain or 0) end)
  local q = needsBoss(b)
  local qname = q and ((DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(q)) or ("quest " .. q)) or nil
  local head = qname and format("Kill %s - quest %s", tostring(b.name), qname) or ("Next boss: " .. tostring(b.name))
  local text
  if need[1] then
    local u = need[1].up
    text = format("%s - drops %s (upgrade: +%s for %s) - roll NEED on %s, GREED on the rest", head, need[1].name,
      fmtGain(u.gain), slotLabel(u.slot), need[1].name)
  elseif #loot > 0 then
    text = format("%s - no upgrade for you: roll GREED", head)
  else
    text = head
  end
  local short = { (qname and format("Kill %s (%s)", tostring(b.name), qname) or ("Next: " .. tostring(b.name)))
    .. (need[1] and (" - NEED " .. need[1].name) or "") }
  local tip = { { title = (qname and "Kill " or "Next boss: ") .. tostring(b.name) } }
  if qname then tip[#tip + 1] = "For your quest " .. qname end
  for _, l in ipairs(loot) do
    tip[#tip + 1] = D.LootLine(l)
  end
  if #loot == 0 then tip[#tip + 1] = "No loot listed" end
  for _, rb in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
    if rb.rare then
      local up
      for _, l in ipairs(D.BossLoot(rb)) do if l.roll == "NEED" then up = l break end end
      tip[#tip + 1] = format("Rare %s (if it's up)%s", tostring(rb.name), up and (": NEED " .. up.name) or "")
    end
  end
  tip[#tip + 1] = "Advice only: DingRush never rolls for you. Right-click: this boss is down"
  return text, short, tip
end

-- #175: the gear card's model (UI.DungeonCard draws it): {title, mode, key, bosses = {{name, mark, state, tip, boss, items, more}}} or nil.
-- Bosses in kill order; a killed one keeps its line but loses its items. Under a boss at most D.ROLL.ITEMS_PER_BOSS upgrades for one of your
-- specs, NEED first, then by gain; more = the rest. Trash only with a NEED item.
do
  local function killedSet(e)
    local r = run()
    if type(r) == "table" and (r.key == nil or r.key == e.key) and type(r.killed) == "table" then return r.killed end
    return {}
  end

  function D.GearCard(lazy)
    local mode, st = D:Active()
    local e = mode or D:Here()
    if not (e and type(e.bosses) == "table") then return nil end
    local nextB, nextI = D:NextBoss(e)
    local killed = killedSet(e)
    local lastDown = D.LastDown(e.bosses, killed)
    local title = tostring(e.name)
    if not mode and not D.WingKnown(e) then -- new #115: the wing is a guess: no boss rows until a creature or boss tells
      return { title = (title:gsub(" %- .*$", "")) .. DOT .. "which wing?", mode = false, key = e.key, bosses = {}, guess = true }
    end
    if mode then
      local g = D.Guide(e.key)
      local done = (st and tonumber(st.runs)) or 0
      local total = tonumber(g and g.runs) or 0
      local n = D.RunsDone(e.key, st) + 1 -- #789: the character's run number; "k of total" is this mode session's
      -- #176: a run beyond the plan is "run 4 · extra", never "run 4 of 4"; no plan: "run 1"
      if total <= 0 then
        title = format("%s%srun %d", title, DOT, n)
      elseif done + 1 > total then
        title = format("%s%srun %d%sextra", title, DOT, n, DOT)
      elseif n == done + 1 then
        title = format("%s%srun %d of %d", title, DOT, n, total)
      else
        title = format("%s%srun %d%s%d of %d", title, DOT, n, DOT, done + 1, total)
      end
    end
    local cap = D.ROLL.ITEMS_PER_BOSS
    local bosses = {}
    for i, b in ipairs(e.bosses) do
      local loot = D.BossLoot(b, lazy)
      local ups, need = {}, false
      for _, l in ipairs(loot) do
        if l.et and l.et.kind ~= "none" and l.up then
          ups[#ups + 1] = l
          if l.roll == "NEED" then need = true end
        end
      end
      if not b.trash or need then
        -- NEED first, then GREED, each by gain; the cap applies after (new #41)
        tsort(ups, function(a, c)
          local na, nc = a.roll == "NEED", c.roll == "NEED"
          if na ~= nc then return na end
          local ga, gc = a.up.gain or 0, c.up.gain or 0
          if ga ~= gc then return ga > gc end
          return (a.chance or 0) > (c.chance or 0)
        end)
        local plain = not b.optional and not b.rare and not b.trash
        -- only a kill (or a finished quest) makes a boss "done"; one a fast group skipped stays open
        local skipped = plain and not killed[b.npc or 0] and i < lastDown
        -- a quest boss whose quest is complete but not handed in is not killed: open, unless it lies before the next
        -- boss (or none is left)
        local down = (b.npc and killed[b.npc]) or (plain and not skipped and ((nextI and i < nextI) or not nextB))
          or (plain and questBossDown(b) and i < lastDown)
        local state = down and "done" or ((nextB ~= nil and nextB == b) and "next" or "")
        local name = b.trash and "Trash" or tostring(b.name)
        local mark = b.rare and "rare" or (b.optional and "optional" or nil)
        local summon = state ~= "done" and DR.Goto and DR.Goto.BossNeed and DR.Goto.BossNeed(b.npc) -- #747
        if summon and not summon.have then mark = "needs the " .. summon.name else summon = nil end
        local items, more = {}, 0
        if state ~= "done" then
          for k, l in ipairs(ups) do
            if k <= cap then
              items[#items + 1] = { item = l.item, name = l.name, chance = l.chance, roll = l.roll, et = l.et, up = l.up }
            else
              more = more + 1
            end
          end
        end
        local tip = { name .. (mark and (" (" .. mark .. ")") or "") ..
          (state == "next" and " - next boss" or (state == "done" and " - down" or "")) }
        for _, l in ipairs(summon and DR.Goto.NeedLines(summon) or {}) do tip[#tip + 1] = l end
        for _, l in ipairs(ups) do tip[#tip + 1] = D.LootLine(l) end
        if loot.pending then tip[#tip + 1] = "Checking the loot..."
        elseif #loot == 0 then tip[#tip + 1] = "No loot listed"
        elseif #ups == 0 then tip[#tip + 1] = "Nothing here is an upgrade for you" end
        tip[#tip + 1] = "Advice only: DingRush never rolls for you."
        bosses[#bosses + 1] = { name = name, mark = mark, state = state, tip = tip, boss = b, items = items, more = more }
      end
    end
    -- #294: outside it, the way in (the entrance, its source, the door) and what it still needs
    local way
    if mode and not D:Here() then
      way = {}
      way[#way + 1] = D.EntranceText and D.EntranceText(e) or nil
      way[#way + 1] = D.NeedsText and D.NeedsText(e) or nil
    end
    return { title = title, mode = mode ~= nil, key = e.key, bosses = bosses, way = way } -- #524: the quests tile has the quests
  end
end

-- Gear sets, a wing's own creatures, the dungeon HUD's view (#115). Data (tools/dungeon.py): items[id].bind (1 pickup, 2 equip) and .set,
-- sets[id] = {name, pieces}, wings[key] = {npc}, a "Trash" row per wing; every number is cMaNGOS's per kill, before the roll.
do
  D.SET = { MOSTLY = 2 } -- a missing set piece is a NEED when at most this many pieces are missing
  D.HUD = { QUESTS = 3, HOP_SEC = 300, CORPSE_SEC = 600, DONE_SEC = 7200 }
  D.doneWings = {} -- [key] = time() the wing's last boss went down (this session)

  local function itemRow(item)
    local d = D.Data()
    local it = d and type(d.items) == "table" and d.items[tonumber(item)]
    return type(it) == "table" and it or nil
  end
  function D.BindOf(item)
    local it = itemRow(item)
    return it and tonumber(it.bind) or nil
  end
  function D.SetOf(item)
    local it = itemRow(item)
    return it and tonumber(it.set) or nil
  end
  function D.SetInfo(id)
    local d = D.Data()
    local s = d and type(d.sets) == "table" and d.sets[tonumber(id)]
    return type(s) == "table" and type(s.pieces) == "table" and s or nil
  end
  local function setName(id, info)
    if info and info.name then return info.name end
    if GetItemSetInfo then
      local ok, n = pcall(GetItemSetInfo, id)
      n = ok and DR.Plain(n) or nil
      if type(n) == "string" and n ~= "" then return n end
    end
    return "set"
  end

  -- what you own of an item: Account.Owned, else this character alone
  function D.OwnedRows(item)
    local A = DR.Account
    if A and A.Owned then
      local ok, rows = pcall(A.Owned, item, equippedSet()) -- the worn items read once per build (D.scope)
      if ok and type(rows) == "table" then return rows end
    end
    return owned(item) and { { me = true, where = "bags", n = 1 } } or {}
  end

  -- The state of a set, worked out once per set inside a D.Memo build (every card row asks).
  function D.SetState(id)
    local info = D.SetInfo(id)
    if not info then return nil end
    local sc = D.scope
    id = tonumber(id)
    if sc then
      sc.sets = sc.sets or {}
      if sc.sets[id] then return sc.sets[id] end
    end
    local out = { id = tonumber(id), name = setName(id, info), have = 0, total = #info.pieces, pieces = {} }
    for _, item in ipairs(info.pieces) do
      local state, who
      local rows = D.OwnedRows(item)
      for _, r in ipairs(rows) do
        if r.me then
          if r.where == "worn" then state = "worn"
          elseif state ~= "worn" and (state == nil or r.where == "bags") then state = (r.where == "bank") and "bank" or "bags" end
        end
      end
      if not state then
        -- an alt's copy counts only from its bags, bank or mail: a piece it wears is bound to it
        for _, r in ipairs(rows) do
          if not r.me and r.where ~= "worn" then state, who = "alt", r.who break end
        end
      end
      if state and state ~= "alt" then out.have = out.have + 1 end
      local row = itemRow(item)
      out.pieces[#out.pieces + 1] = { item = item, name = D.ItemName(item), state = state or "missing", who = who,
        slot = row and row.inv, bind = row and tonumber(row.bind) or nil, req = row and tonumber(row.req) or nil }
    end
    if sc then sc.sets[id] = out end
    return out
  end

  -- {set = SetState, piece = its row} of an item that belongs to a set, else nil
  function D.SetPiece(item)
    local id = D.SetOf(item)
    local st = id and D.SetState(id)
    if not st then return nil end
    for _, p in ipairs(st.pieces) do if p.item == tonumber(item) then return st, p end end
    return nil
  end

  local function money(c)
    local N = DR.Nav
    if N and N.FmtMoney then return N.FmtMoney(c) end
    return tostring(floor(c)) .. "c"
  end
  -- what to do with a copy you have no use for, by its bind type (never "AH or mail" for a bound one)
  local function spare(item, bind)
    if bind == 1 then return "It binds when picked up: vendor it." end
    local price
    local C = DR.Craft
    if C and C.AHPrice then
      local ok, v = pcall(C.AHPrice, item)
      price = ok and tonumber(v) or nil
    end
    local alt
    local A = DR.Account
    if A and A.Helpers then
      local ok, hs = pcall(A.Helpers)
      alt = ok and type(hs) == "table" and hs[1] and hs[1].name or nil
    end
    local s = price and format("Sell it on the auction house (about %s)", money(price)) or "Sell it on the auction house"
    if alt then s = s .. format(" or mail it to %s", tostring(alt)) end
    return s .. "."
  end

  -- armour of this item that your class wears now or at level + SOON (cloaks, rings and the like: always)
  function D.ArmorFits(item)
    local a = armorOf(item, invType(item))
    if not a then return true end
    local cls, lv = classFile(), myLevel()
    return a == D.OwnArmor(cls, lv) or a == D.OwnArmor(cls, lv + D.ROLL.SOON)
  end

  -- armour your class ever wears (up to level 60): a paladin's mail set stays its set at 40 when plate is worn
  function D.ArmorEverWorn(item)
    local a = armorOf(item, invType(item))
    if not a then return true end
    local best = D.OwnArmor(classFile(), 60)
    return best ~= nil and D.ROLL.RANK[a] ~= nil and D.ROLL.RANK[a] <= (D.ROLL.RANK[best] or 0)
  end

  -- The set rule of D.RollEtiquette(item), changing et in place: a piece you have: GREED, with what to do with it;
  -- a missing main-spec upgrade: NEED; a missing piece you would wear, with at most D.SET.MOSTLY missing (or
  -- settings.dungeonSetNeed): NEED, else GREED; a piece an alt has, bind on equip: GREED (mail it over).
  function D.SetRule(et, item, p)
    local st, piece = D.SetPiece(item)
    if not st then return end
    -- only armour your class wears now or at level + SOON, but owned pieces keep the set whatever you wear now
    -- (a paladin at 40 in plate); a class that never wears it (a mage on mail) gets no set line
    if not (st.have > 0 and D.ArmorEverWorn(item)) and not D.ArmorFits(item) then return end
    local armor = armorOf(item, invType(item))
    et.set = { id = st.id, name = st.name, have = st.have, total = st.total, state = piece.state }
    local level = myLevel()
    local req = piece.req
    local late = req and req > level and format(" Needs level %d: bank it until then.", req) or ""
    if piece.state == "worn" or piece.state == "bags" or piece.state == "bank" then
      local where = piece.state == "worn" and "wearing it" or (piece.state == "bank" and "it is in your bank" or "it is in your bags")
      et.kind, et.rule, et.roll = "set", 10, "GREED"
      et.why = format("Greed: you have it (%s). %s", where, spare(item, piece.bind))
      return
    end
    if piece.state == "alt" and piece.bind ~= 1 then
      et.kind, et.rule, et.roll = "set", 13, "GREED"
      et.why = format("Greed: %s has it already; it can be mailed over.", tostring(piece.who or "an alt"))
      return
    end
    local mine = D.Char() or {}
    if et.kind == "main" then
      et.more = format("Piece %d of %d of %s.%s", st.have + 1, st.total, st.name, late)
      return
    end
    local inv = invType(item)
    if inv and D.NeverUpgrade(item, inv, mine.spec, mine) then return end
    local missing = st.total - st.have
    local opt = type(DR.U.settings) == "function" and (DR.U.settings() or {}).dungeonSetNeed
    if missing <= D.SET.MOSTLY or opt then
      et.kind, et.spec, et.rule, et.roll = "set", mine.spec, 11, "NEED"
      -- "completes" only for the last piece
      if st.have + 1 >= st.total then
        et.why = format("Need: it completes your %s (%d of %d).%s", st.name, st.total, st.total, late)
      else
        et.why = format("Need: a piece of your %s (%d of %d).%s", st.name, st.have + 1, st.total, late)
      end
      local sure, maybe = D.Contenders(et.profile or D.ItemProfile(item), D.Party(),
        { name = UnitName and DR.Plain((UnitName("player"))) or nil, class = classFile(), level = level })
      if armor and #sure + #maybe > 0 then et.more = format("A %s wearer is in the group.", armor) end
    else
      et.kind, et.rule, et.roll = "set", 12, "GREED"
      et.why = format("Greed: a piece of %s, you have %d of %d.%s", st.name, st.have, st.total, late)
    end
  end

  -----------------------------------------------------------------------
  -- wings
  -----------------------------------------------------------------------
  local function inGroup()
    if IsInGroup and DR.Plain(IsInGroup()) then return true end
    local n = GetNumGroupMembers and num(GetNumGroupMembers()) or 0
    return n > 1
  end
  -- #294: Scarlet Monastery all-four: when a group forms, keep open wings even after they go grey.
  local function smEntry(e)
    return e and type(e.key) == "string" and e.key:sub(1, 16) == "ScarletMonastery"
  end
  local wingIdx, wingFor
  local function index()
    local d = D.Data()
    local w = d and d.wings
    if wingFor == w and wingIdx then return wingIdx end
    wingIdx, wingFor = {}, w
    for key, list in pairs(type(w) == "table" and w or {}) do
      local e = D.Entry(key)
      local inst = e and tonumber(e.instance)
      if inst and type(list) == "table" then
        wingIdx[inst] = wingIdx[inst] or {}
        for _, npc in ipairs(list) do wingIdx[inst][npc] = key end
      end
    end
    return wingIdx
  end

  -- true when the data names creatures for the wings of e's instance (without them the first wing is the answer)
  function D.HasWings(e)
    local d = D.Data()
    if not (d and type(d.wings) == "table" and e) then return false end
    for _, x in ipairs(D.Siblings(e)) do
      local w = d.wings[x.key]
      if type(w) == "table" and #w > 0 then return true end
    end
    return false
  end

  -- A creature seen inside: when it belongs to another wing of this instance than the run says (or a guess), the
  -- run moves to that wing and keeps its kills. -> the wing's key or nil.
  function D.NoteWing(npc, instance)
    local key = index()[tonumber(instance)] and index()[tonumber(instance)][tonumber(npc)]
    if not key then return nil end
    local mode = D:Active()
    if mode then return key end
    local f = D.free
    if type(f) == "table" and f.key == key then
      if f.guess then f.guess = nil; D.Dirty("state") end
      return key
    end
    if type(f) == "table" and f.key ~= key and not f.left then
      f.key, f.guess = key, nil -- the same run, another wing: its kills stay
    else
      D.free = D.FreshRun(key, true)
      D.free.guess = nil
    end
    D.Dirty()
    return key
  end

  -- true when this wing is not a guess: a single-wing dungeon, dungeon mode's, or told by a creature or a boss
  function D.WingKnown(e)
    e = e or D:Here()
    if not e then return false end
    if #D.Siblings(e) <= 1 then return true end
    local mode = D:Active()
    if mode and mode.key == e.key then return true end
    local f = D.free
    return type(f) == "table" and f.key == e.key and not f.guess
  end

  function D.WingDone(key)
    if key then D.doneWings[key] = time and time() or 0 end
  end
  local function wingDone(key)
    local t = D.doneWings[key]
    return t ~= nil and (not time or time() - t < D.HUD.DONE_SEC)
  end

  -- the wings of e's instance in level order: {key, name, lo, hi, state = "here" | "done" | "open", quests, missing,
  -- bosses}. missing: the set pieces you lack that this wing's bosses or trash give.
  function D.Wings(e)
    local out = {}
    if not e then return out end
    local sib = D.Siblings(e)
    local setItems = {}
    for _, x in ipairs(sib) do
      for _, b in ipairs(type(x.bosses) == "table" and x.bosses or {}) do
        for _, l in ipairs(type(b.loot) == "table" and b.loot or {}) do
          local id = D.SetOf(l[1])
          if id and not setItems[id] then setItems[id] = D.SetState(id) end
        end
      end
    end
    local lack = {}
    for _, st in pairs(setItems) do
      for _, p in ipairs(st.pieces) do if p.state == "missing" or p.state == "alt" then lack[p.item] = true end end
    end
    -- a piece every wing gives (a shared table on every mob) does not tell the wings apart
    local inWings = {}
    for _, x in ipairs(sib) do
      local here = {}
      for _, b in ipairs(type(x.bosses) == "table" and x.bosses or {}) do
        for _, l in ipairs(type(b.loot) == "table" and b.loot or {}) do here[l[1]] = true end
      end
      for item in pairs(here) do inWings[item] = (inWings[item] or 0) + 1 end
    end
    for _, x in ipairs(sib) do
      local w = { key = x.key, name = x.name, lo = x.lo, hi = x.hi, quests = {}, missing = {}, bosses = 0, clear = x.clear }
      for _, b in ipairs(type(x.bosses) == "table" and x.bosses or {}) do
        if not b.rare and not b.trash and not b.optional then w.bosses = w.bosses + 1 end
        for _, q in ipairs(type(b.quests) == "table" and b.quests or {}) do
          local qs = D.QuestStatus(q)
          if (qs == "do" or qs == "turnin") and not w.quests[tonumber(q)] then
            w.quests[tonumber(q)] = true
            w.quests[#w.quests + 1] = tonumber(q)
          end
        end
        for _, l in ipairs(type(b.loot) == "table" and b.loot or {}) do
          if lack[l[1]] and (inWings[l[1]] or 0) < #sib then w.missing[#w.missing + 1] = l[1] end
        end
      end
      w.state = (e.key == x.key) and "here" or (wingDone(x.key) and "done" or "open")
      out[#out + 1] = w
    end
    tsort(out, function(a, b) return (a.lo or 0) < (b.lo or 0) end)
    return out
  end

  -- The wing to do next: open wings scored by their quest bosses in your log (3 each), set pieces you lack (2),
  -- your level in the window (1; a rank, not a rule). #294 SM all-four in a group: a grey open wing still scores.
  -- -> {key, name, why} or nil.
  function D.NextWing(e)
    local level = myLevel()
    local smAll = smEntry(e) and inGroup()
    local best
    for _, w in ipairs(D.Wings(e)) do
      if w.state == "open" then
        local score = 3 * #w.quests + 2 * #w.missing + ((w.lo or 0) <= level and level <= (w.hi or 99) and 1 or 0)
        if score == 0 and smAll then score = 1 end
        if score > 0 and (not best or score > best.score or (score == best.score and (w.lo or 0) < (best.lo or 0))) then
          best = { score = score, key = w.key, name = w.name, lo = w.lo, w = w }
        end
      end
    end
    if not best then return nil end
    local why = {}
    if #best.w.quests > 0 then why[#why + 1] = format("%d quest boss%s", #best.w.quests, #best.w.quests == 1 and "" or "es") end
    if #best.w.missing > 0 then why[#why + 1] = D.ItemName(best.w.missing[1]) end
    if #why == 0 then why[1] = format("level %d to %d", best.w.lo or 0, best.w.hi or 0) end
    return { key = best.key, name = best.name, why = tconcat(why, ", ") }
  end

  -- true when an open wing has a reason (a quest of yours, a set piece you lack) to keep the dungeon screen for
  -- the hop. Your level alone is no reason, except #294 Scarlet Monastery in a group (all four wings).
  function D.WingWorth(e)
    for _, w in ipairs(D.Wings(e)) do
      if w.state == "open" and (#w.quests > 0 or #w.missing > 0) then return true end
    end
    if smEntry(e) and inGroup() then
      for _, w in ipairs(D.Wings(e)) do if w.state == "open" then return true end end
    end
    return false
  end

  -- Holds (the plan does not take over): only while it can be true and you are in a group. corpse: you died inside this run and are
  -- not back in (D.HUD.CORPSE_SEC); hop: the wing is done and an open one is worth it (D.HUD.HOP_SEC). r.outT is stamped at
  -- PLAYER_ENTERING_WORLD outside (r.left comes a second later, from D:OnWorld).
  function D.Hold()
    if D:Here() then return nil end
    local r = run()
    if type(r) ~= "table" or not time then return nil end
    local out = r.outT or r.left
    if not out then return nil end
    local age = time() - out
    if not inGroup() then return nil end
    if r.died then
      if age < D.HUD.CORPSE_SEC then return { kind = "corpse", key = r.key, left = D.HUD.CORPSE_SEC - age } end
    elseif r.finished and age < D.HUD.HOP_SEC then
      local e = D.Entry(r.key)
      if e and #D.Siblings(e) > 1 and D.WingWorth(e) then return { kind = "hop", key = r.key, left = D.HUD.HOP_SEC - age } end
    end
    return nil
  end
  DR:On("PLAYER_ENTERING_WORLD", function()
    local inside = IsInInstance and DR.Plain((IsInInstance()))
    local r = run()
    if type(r) ~= "table" then return end
    if inside then
      r.outT, r.died = nil, nil
    else
      r.outT = r.outT or (time and time() or nil)
      if r.died and not (D.DeadNow and D.DeadNow()) then r.died = nil end -- raised before you left: no corpse run
    end
  end)

  -- the view
  -- "2/4": the quest's objectives done of all (the quest log's own count), nil when it tells none
  function D.QuestProgress(q)
    local f = C_QuestLog and C_QuestLog.GetQuestObjectives
    if not (f and q) then return nil end
    local ok, t = pcall(f, q)
    t = ok and DR.Plain(t) or nil
    if type(t) ~= "table" or #t == 0 then return nil end
    local done = 0
    for _, o in ipairs(t) do if type(o) == "table" and DR.Plain(o.finished) then done = done + 1 end end
    return format("%d/%d", done, #t)
  end

  local function questName(q)
    local N = DR.Nav
    return (N and N.QuestName and N.QuestName(q)) or ("quest " .. tostring(q))
  end

  -- the dungeon quests in your log this wing's bosses finish (or all of the dungeon's): {q, name, status, obj,
  -- boss}, at most D.HUD.QUESTS, more = the rest
  function D.HudQuests(e)
    local seen, list = {}, {}
    local function add(q, boss)
      q = tonumber(q)
      if not q or seen[q] then return end
      local st = D.QuestStatus(q)
      if st == "do" or st == "turnin" then
        seen[q] = true
        list[#list + 1] = { q = q, name = questName(q), status = st, obj = st == "do" and D.QuestProgress(q) or nil, boss = boss }
      end
    end
    for _, b in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
      for _, q in ipairs(type(b.quests) == "table" and b.quests or {}) do add(q, b.name) end
    end
    for _, q in ipairs(D.LogQuestsFor(e.key)) do add(q) end
    tsort(list, function(a, b) if a.status ~= b.status then return a.status == "turnin" end return a.q < b.q end)
    local out = { more = 0 }
    for i, x in ipairs(list) do
      if i <= D.HUD.QUESTS then out[#out + 1] = x else out.more = out.more + 1 end
    end
    return out
  end

  -- The NEED item with the biggest gain for a boss, else nil (the GEAR tile has the rest)
  local function needItem(b)
    local best
    for _, l in ipairs(D.BossLoot(b)) do
      if l.roll == "NEED" and l.up and (not best or (l.up.gain or 0) > (best.up.gain or 0)) then best = l end
    end
    return best
  end

  function D.HudBuild()
    local e = D:Here()
    local hold = D.Hold()
    if not e then
      if hold then return { key = hold.key, hold = hold.kind, now = { kind = "hold", text = hold.kind == "corpse" and "Back to the dungeon" or "Next wing with your group" } } end
      return nil
    end
    local view = { key = e.key, name = e.name, known = D.WingKnown(e), wings = D.Wings(e), quests = D.HudQuests(e) }
    if not view.known then
      local inst = tostring(e.name):gsub(" %- .*$", "")
      view.now = { kind = "wing", text = inst .. ": fight a mob and the wing shows" }
    else
      local b, i = D:NextBoss(e)
      if b then
        local need = needItem(b)
        local total, at = 0, 0
        for k, x in ipairs(e.bosses or {}) do
          if not x.trash and not x.rare and not x.optional then
            total = total + 1
            if k <= i then at = total end
          end
        end
        if b.optional or b.rare then at = math.min(at + 1, total) end
        view.now = { kind = "boss", boss = b, text = "Kill " .. tostring(b.name), index = max(at, 1), total = total,
          need = need and need.name or nil, needItem = need and need.item or nil, wing = e.name }
      else
        local first = view.quests[1]
        if first and first.status == "turnin" then
          view.now = { kind = "turnin", text = "Hand in " .. first.name, q = first.q }
        else
          view.now = { kind = "done", text = tostring(e.name) .. " cleared" }
        end
      end
      view.next = D.NextWing(e)
      -- the set of this wing: the first set the wing's items name
      for _, b2 in ipairs(type(e.bosses) == "table" and e.bosses or {}) do
        for _, l in ipairs(type(b2.loot) == "table" and b2.loot or {}) do
          local id = D.SetOf(l[1])
          if id and not view.set then
            local st0 = D.SetState(id)
            if st0 and ((st0.have > 0 and D.ArmorEverWorn(l[1])) or D.ArmorFits(l[1])) then view.set = st0 end
          end
        end
      end
    end
    view.hold = hold and hold.kind or nil
    return view
  end
  function D.HudView()
    if D.Memo then return (D.Memo("hud", D.HudBuild)) end
    return D.HudBuild()
  end

  -- right-click on the NOW boss row: this boss is down (D:Click's, where the tip row shows it)
  function D.NowBossDown()
    local v = D.HudView()
    local b = v and v.now and v.now.kind == "boss" and v.now.boss
    if not (b and b.npc) then return false end
    D:Killed(b.npc)
    say(tostring(b.name) .. " marked down")
    D.Dirty()
    return true
  end

  -- a death inside: the run waits for you (the corpse run), the plan does not take over
  DR:On("PLAYER_DEAD", function()
    local r = D:Here() and run() or nil
    if type(r) == "table" then r.died = true end
  end)
  -- raised inside (a resurrection, the spirit healer inside): not a corpse run. A ghost still is one.
  local function deadNow()
    return UnitIsDeadOrGhost and DR.Plain((UnitIsDeadOrGhost("player"))) and true or false
  end
  D.DeadNow = deadNow
  for _, ev in ipairs({ "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do
    DR:On(ev, function()
      local r = D:Here() and run() or nil
      if type(r) == "table" and r.died and not deadNow() then r.died = nil end
    end)
  end
end

-- #153: the locals the later parts use (each re-localizes them from D._)
D._.run, D._.bossLine = run, bossLine
