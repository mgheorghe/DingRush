-- Nodes, part 2/3 (#153): the weapon master (#146), the gold the plan has spoken for.
local _, DR = ...
local Nodes = DR.Nodes
local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- #153: the earlier parts' locals (Nodes._)
local K, WEAPON, RANGED, CAN, WEIGHT = Nodes._.K, Nodes._.WEAPON, Nodes._.RANGED, Nodes._.CAN, Nodes._.WEIGHT
local MASTERS, MASTER_SIDE, help, pause = Nodes._.MASTERS, Nodes._.MASTER_SIDE, Nodes._.help, Nodes._.pause
local PD, mins, mapName, classToken = Nodes._.PD, Nodes._.mins, Nodes._.mapName, Nodes._.classToken
local side, copperPerSec, skip, levelSec = Nodes._.side, Nodes._.copperPerSec, Nodes._.skip, Nodes._.levelSec
local walk, nearestService = Nodes._.walk, Nodes._.nearestService
-- 2. Weapon master (#146): a weapon whose skill you lack, from your bags, a plan quest reward, a vendor in the master's
-- city or where the plan plays, or that city's auction house (Craft.AHPrice). #159: the loadout's worth with it, by the slot's
-- share of a kill over WEAPON_LEVELS levels with the skill-up priced (Nodes.SkillUp), against the fee and price; the best net goes to P:Try.
local function itemLink(bag, slot)
  local C = C_Container
  local f = (C and C.GetContainerItemLink) or GetContainerItemLink
  if not f then return nil end
  local ok, v = pcall(f, bag, slot)
  return ok and DR.Plain(v) or nil
end
local function numSlots(bag)
  local C = C_Container
  local f = (C and C.GetContainerNumSlots) or GetContainerNumSlots
  local ok, v = pcall(f or function() return 0 end, bag)
  return ok and tonumber(DR.Plain(v)) or 0
end
local function weaponOf(link)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (f and link) then return nil end
  local ok, id, _, _, _, _, classID, sub = pcall(f, link)
  if not ok or tonumber(DR.Plain(classID)) ~= 2 then return nil end
  return tonumber(DR.Plain(sub)), tonumber(DR.Plain(id))
end
-- DPS of a link or an item ID (Gear.ItemDPS: the item's stats, else GearQuest's itemStats)
local function dpsOf(item)
  local G = DR.Gear
  if G and G.ItemDPS then return G.ItemDPS(item) end
  local f = (C_Item and C_Item.GetItemStats) or GetItemStats
  if not (f and item) then return nil end
  local ok, st = pcall(f, type(item) == "number" and ("item:" .. item) or item)
  return ok and type(st) == "table" and tonumber(DR.Plain(st.ITEM_MOD_DAMAGE_PER_SECOND_SHORT)) or nil
end
local function itemName(link)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local ok, n = pcall(f and DR.ItemInfo or function() return nil end, link) -- #177: kept per item
  n = ok and DR.Plain(n) or nil
  return type(n) == "string" and n or (type(link) == "string" and link:match("%[(.-)%]")) or nil
end
-- skill spell known? (Train.Known: C_SpellBook, IsSpellKnown, IsPlayerSpell)
local function knows(spell)
  local T = DR.Train
  return T and T.Known and T.Known(spell) or false
end
-- "bow", "gun", "staff": what the step calls the weapon you use
local function weaponWord(sub)
  local w = sub and WEAPON[sub] and WEAPON[sub][2]:lower() or nil
  if not w then return "weapon" end
  if w == "staves" then return "staff" end
  return (w:gsub("^one%-handed ", ""):gsub("^two%-handed ", ""):gsub("s$", ""))
end
-- the weapon master's fee for a skill: Forever's as read at a master's window, else Classic's
local function feeFor(skill)
  local T = DR.Train
  local v = T and T.WeaponFee and tonumber((T.WeaponFee(skill))) or nil
  return v and v > 0 and v or K.WEAPON_COPPER
end
Nodes.WeaponFee = feeFor

-- #159: an item's stats (GetItemStats keys): a link's or the item's own, else GearQuest's itemStats
local GQ_STAT = { sta = "ITEM_MOD_STAMINA_SHORT", str = "ITEM_MOD_STRENGTH_SHORT", agi = "ITEM_MOD_AGILITY_SHORT",
  int = "ITEM_MOD_INTELLECT_SHORT", spi = "ITEM_MOD_SPIRIT_SHORT", defense = "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT",
  damageDone = "ITEM_MOD_SPELL_POWER_SHORT", sp = "ITEM_MOD_SPELL_POWER_SHORT", ap = "ITEM_MOD_ATTACK_POWER_SHORT",
  armor = "RESISTANCE0_NAME", dps = "ITEM_MOD_DAMAGE_PER_SECOND_SHORT",
  TWO_HAND = { [1] = true, [5] = true, [6] = true, [8] = true, [10] = true } } -- weapon subclasses held in both hands
local function statsOf(item)
  local out = {}
  local f = (C_Item and C_Item.GetItemStats) or GetItemStats
  local arg = type(item) == "number" and ("item:" .. item) or item
  if f and arg then
    local ok, t = pcall(f, arg)
    if ok and type(t) == "table" then
      for k, v in pairs(t) do v = tonumber(DR.Plain(v)); if v then out[k] = v end end
    end
  end
  for _ in pairs(out) do return out end
  local id = type(item) == "number" and item or (type(item) == "string" and tonumber(item:match("item:(%d+)"))) or nil
  local G = _G.GearQuest
  local s = id and type(G) == "table" and type(G.Data) == "table" and type(G.Data.itemStats) == "table"
    and G.Data.itemStats[id] or nil
  for k, v in pairs(type(s) == "table" and s or {}) do
    local key = type(k) == "string" and GQ_STAT[k] or nil
    if type(key) == "string" and tonumber(v) then out[key] = (out[key] or 0) + tonumber(v) end
  end
  return out
end
-- #159: what an item is worth at your gear weights (Live:StatScore, the gear advisor's): score, its DPS, the
-- part of the score the DPS is (the part a skill below the cap cuts)
local function valueOf(item)
  local st = statsOf(item)
  local dps = st.ITEM_MOD_DAMAGE_PER_SECOND_SHORT or dpsOf(item) or 0
  st.ITEM_MOD_DAMAGE_PER_SECOND_SHORT = dps > 0 and dps or nil
  local L = DR.Live
  local score, dpsW
  if L and L.StatScore then
    local ok, a, b = pcall(L.StatScore, L, st, K.HYBRID_SP)
    if ok then score, dpsW = tonumber(a), tonumber(b) end
  end
  dpsW = dpsW or 1
  return score or dps * dpsW, dps, dps * dpsW
end
Nodes.ItemValue = valueOf
-- "shield", "off-hand item", "dagger": what the step calls the off-hand you hold
local function offWord(link)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  local loc
  if f then
    local ok, _, _, _, l = pcall(f, link)
    loc = ok and DR.Plain(l) or nil
  end
  if loc == "INVTYPE_SHIELD" then return "shield" end
  local sub = weaponOf(link)
  if sub then return weaponWord(sub) end
  return "off-hand item"
end

-- What you can learn and what you use: {can = {sub = true}, wt = {melee, ranged}, cur = {[16], [17], [18]}
-- worth (valueOf), than = {[16], [17], [18]} words, names = {[16], [17], [18]}}
local function mine()
  local cls = classToken()
  local me = { can = {}, wt = WEIGHT[cls] or { 0.6, 0.05 }, cur = { [16] = 0, [17] = 0, [18] = 0 }, than = {}, names = {} }
  for _, s in ipairs(CAN[cls] or {}) do me.can[s] = true end
  for _, slot in ipairs({ 16, 17, 18 }) do
    local link = GetInventoryItemLink and DR.Plain(GetInventoryItemLink("player", slot)) or nil
    if link then
      me.cur[slot] = valueOf(link) or 0
      me.than[slot] = slot == 17 and offWord(link) or weaponWord((weaponOf(link)))
      me.names[slot] = itemName(link)
    end
  end
  return me
end
Nodes.Mine = mine
-- #483: whether you know the skill of a weapon subclass (nil: not a weapon you can use)
function Nodes.WeaponKnows(sub) local w = WEAPON[sub] return w and knows(w[1]) or false end

-- An item (link or ID) of subclass sub: {sub, skill, name, gain (the loadout's worth over yours; a two-hander takes
-- the off-hand too), share (of a kill), dpsPart, ranged, two, than} or nil (a skill you know or can't learn, or not
-- WEAPON_MIN better).
local function judge(me, sub, item, name)
  local w = WEAPON[sub]
  if not (w and me.can[sub] and item) or knows(w[1]) then return nil end
  local v, d, dv = valueOf(item)
  if not (d and d > 0) then return nil end
  local ranged, two = RANGED[sub], GQ_STAT.TWO_HAND[sub]
  local cur, new, than
  if ranged then
    cur, new, than = me.cur[18] or 0, v, me.than[18]
  else
    cur = (me.cur[16] or 0) + (me.cur[17] or 0)
    new = v + (two and 0 or (me.cur[17] or 0))
    than = me.than[16]
    if two and me.than[17] then than = than and (than .. " and " .. me.than[17]) or me.than[17] end
  end
  local gain = cur <= 0 and 1 or (new / cur - 1)
  if gain < K.WEAPON_MIN then return nil end
  local share = (ranged and me.wt[2] or me.wt[1]) * min(1, gain)
  local over = ranged and me.names[18] or me.names[16]
  if not ranged and two and me.names[17] then over = over and (over .. " + " .. me.names[17]) or me.names[17] end
  return { sub = sub, skill = w[2], name = name or "the weapon", gain = gain, share = share, ranged = ranged, two = two,
    than = than, over = over, dps = d, dpsPart = new > 0 and min(1, dv / new) or 1, worth = new, worthNow = cur }
end

-- #159: a new weapon skill from 1 to the cap (5 x level) against a mob of your level, Classic's rules: a skill-up roll
-- per landed swing (vmangos Player::UpdateCombatSkills), 3 x lvldif x (cap - skill) / level % x Intellect / 10, at least
-- 1 %. Attack table: tools/combat.py player_melee_table (vmangos 1.12). Returns fighting seconds, damage share, landed swings.
local function grey(L)
  if L <= 5 then return 0 end
  if L <= 39 then return L - 5 - floor(L / 10) end
  if L <= 59 then return L - 1 - floor(L / 5) end
  return L - 9
end
local function swingAt(pl, skill, ranged)
  local d = max(0, 5 * pl - skill)
  local low = pl < 10 and pl / 10 or 1
  local avoid = (5 + (d > 10 and 0.2 * d or 0.1 * d)) + (5 + 0.1 * d) + (ranged and 0 or (5 + 0.1 * d))
  avoid = min(K.AVOID_CAP, avoid * low / 100)
  local glance, gd = 0, 1
  if not ranged then
    glance = 0.1
    gd = (min(0.91, max(0.01, 1.3 - 0.05 * d)) + min(0.99, max(0.2, 1.2 - 0.03 * d))) / 2
  end
  local land = 1 - avoid
  local crit = min(land - glance, max(0, 5 - 0.2 * d) / 100)
  return land - glance * (1 - gd) + crit, land
end
function Nodes.SkillUp(level, ranged, int, from)
  level = max(1, floor(tonumber(level) or 1))
  int = tonumber(int) or DR.Num(UnitStat, "player", 4) or (15 + level)
  local cap = 5 * level
  local lvd = max(3, level - grey(level))
  local top = swingAt(level, cap, ranged)
  local sec, dmg, hits = 0, 0, 0
  for s = max(1, from or 1), cap - 1 do
    local p = min(1, max(K.SKILL_PMIN, 3 * lvd * (cap - s) / level / 100 * int / 10))
    local f, land = swingAt(level, s, ranged)
    local t = K.SWING_SEC / (p * land)
    sec, dmg, hits = sec + t, dmg + t * f, hits + 1 / p
  end
  if sec <= 0 then return 0, 1, 0 end
  return sec, min(1, dmg / sec / max(0.01, top)), hits
end

-- The best unlearned weapon in your bags (src "bag"), or nil.
function Nodes.WeaponWant(me)
  me = me or mine()
  local best
  for bag = 0, 4 do
    for slot = 1, numSlots(bag) do
      local link = itemLink(bag, slot)
      local sub, id = nil, nil
      if link then sub, id = weaponOf(link) end
      local c = sub and judge(me, sub, link, itemName(link)) or nil
      if c and (not best or c.share > best.share) then
        c.src, c.item = "bag", id
        best = c
      end
    end
  end
  return best
end

-- QuestieDB's weapons around your level that your class can learn: {id, sub, req, name, quests, vendors}.
-- Read once a level (ItemDB has every item: the pass yields as it goes).
local widx, wjob
-- One pass over the ids, from where the job stopped; stop() true yields the slice (nil), else the finished list.
local function indexPass(job, can, stop, yield)
  local D = _G.ItemDB
  local function get(id, f)
    local okG, v = pcall(D.Get, id, f)
    if okG then return v end
    return nil
  end
  local ids, list = job.ids, job.list
  while job.k <= #ids do
    local id = ids[job.k]
    job.k = job.k + 1
    if tonumber(get(id, "class")) == 2 then
      local sub, req = tonumber(get(id, "subClass")), tonumber(get(id, "requiredLevel")) or 0
      if sub and can[sub] and req <= job.level + K.IDX_AHEAD and req >= job.level - K.IDX_BEHIND then
        local q, v, n = get(id, "questRewards"), get(id, "vendors"), get(id, "name")
        list[#list + 1] = { id = id, sub = sub, req = req, name = type(n) == "string" and n or nil,
          quests = type(q) == "table" and q or nil, vendors = type(v) == "table" and v or nil }
      end
    end
    if job.k % 500 == 0 then
      if yield then yield() end
      if stop and stop() and job.k <= #ids then return nil end
    end
  end
  widx, wjob = { level = job.level, cls = job.cls, list = list }, nil
  return list
end
local function newJob(level)
  local D = _G.ItemDB
  if not (type(D) == "table" and D.Get and D.GetAllIds) or D.__dingrush then return nil end
  local ok, ids = pcall(D.GetAllIds)
  if not (ok and type(ids) == "table") then return nil end
  return { level = level, cls = classToken(), ids = ids, k = 1, list = {} }
end

function Nodes.WeaponIndex(level, can)
  if widx and widx.level == level and widx.cls == classToken() then return widx.list end
  local job = newJob(level)
  if not job then return {} end
  return indexPass(job, can, nil, pause)
end
-- The index when already read for this level and class, else nil (never scans).
function Nodes.WeaponIndexCached(level)
  if widx and widx.level == level and widx.cls == classToken() then return widx.list end
end
-- A timer-safe read: the slice up to stop(), resumed by the next call; nil while more is left.
function Nodes.WeaponIndexStep(level, can, stop)
  local list = Nodes.WeaponIndexCached(level)
  if list then return list end
  if not (wjob and wjob.level == level and wjob.cls == classToken()) then wjob = newJob(level) end
  if not wjob then return {} end
  return indexPass(wjob, can, stop, nil)
end
function Nodes.ResetWeapons() widx, wjob = nil, nil end

-- What a vendor asks for an item: Naowh's price, one seen at a merchant (Supply), else four times what a
-- vendor pays for it (Classic's rule).
local function buyPrice(id)
  local C, S = DR.Craft, DR.Supply
  local v = C and C.VendorPrice and tonumber((C.VendorPrice(id))) or nil
  if v and v > 0 then return v end
  local db = S and S.Db and S:Db()
  local seen = db and type(db.prices) == "table" and db.prices[id]
  if type(seen) == "table" and tonumber(seen[1]) then return tonumber(seen[1]) end
  local sell = C and C.SellPrice and tonumber((C.SellPrice(id))) or nil
  return sell and sell > 0 and sell * 4 or nil
end

-- Every weapon worth a master's stop: the bags', and the index's as quest rewards on this plan, from a vendor
-- or on the auction house. Sorted by share, best first.
function Nodes.WeaponCands(P, me)
  me = me or mine()
  local level = P.env.level
  local out = {}
  local bag = Nodes.WeaponWant(me)
  if bag then out[1] = bag end
  local list = Nodes.WeaponIndex(level, me.can)
  if #list > 0 then
    local _, _, LV = walk(P.seq, P.hc)
    local turn = {}
    for k, it in ipairs(P.seq) do
      local q = type(it.s) == "table" and it.s.type == "TURNIN" and it.s.q or nil
      if q and not turn[q] then turn[q] = { k = k, lv = LV[k + 1] or level, name = it.s.name } end
    end
    local C = DR.Craft
    local ah = C and C.AHPrice and (not C.PriceSource or C.PriceSource() ~= "vendor only")
    local function add(base, src, extra)
      local c = {}
      for k, v in pairs(base) do c[k] = v end
      for k, v in pairs(extra) do c[k] = v end
      c.src = src
      out[#out + 1] = c
    end
    for i, e in ipairs(list) do
      local c = judge(me, e.sub, e.id, e.name or itemName(e.id))
      if c then
        c.item = e.id
        for _, q in ipairs(e.quests or {}) do
          local t = turn[q]
          if t and t.lv >= e.req then add(c, "quest", { q = q, quest = t.name, lo = t.k + 1 }) end
        end
        if e.req <= level then
          local vp = e.vendors and buyPrice(e.id)
          if vp then add(c, "vendor", { vendors = e.vendors, price = vp }) end
          local ap = ah and tonumber((C.AHPrice(e.id))) or nil
          if ap and ap > 0 then add(c, "ah", { price = ap }) end
        end
      end
      if i % 100 == 0 then pause() end
    end
  end
  table.sort(out, function(a, b)
    if a.share ~= b.share then return a.share > b.share end
    return (a.price or 0) < (b.price or 0)
  end)
  return out
end

-- The weapon master of a skill: {npc, name, map, x, y}, yards from ref. #159: given the plan's stops, the master
-- nearest to where you are or to any stop the plan makes, so a city visit already planned is the one used (P:Try
-- then prices the detour from that stop); the services index's coordinates (QuestieDB spawns) win over MASTERS'.
function Nodes.Master(sub, ref, stops)
  local sd = side()
  local function teaches(id)
    local e = MASTERS[id]
    if not e then return false end
    for _, s in ipairs(e[5]) do if s == sub then return true end end
    return false
  end
  if type(stops) == "table" and #stops > 0 then
    local at = {} -- npc -> place: the services index's, else MASTERS' (your side's)
    local L = DR.Live
    local k = 0
    for ui, list in pairs(L and L.services or {}) do
      for _, n in ipairs(list) do
        k = k + 1
        if teaches(n.id) and not at[n.id] then at[n.id] = { npc = n.id, name = n.name, map = ui, x = n.x, y = n.y } end
        if k % 400 == 0 then pause() end
      end
    end
    for id, e in pairs(MASTERS) do
      local x, y = Nodes.MasterSpot(id)
      if not at[id] and x and teaches(id) and MASTER_SIDE[e[2]] == sd then
        at[id] = { npc = id, name = e[1], map = e[2], x = x, y = y }
      end
    end
    local best, bd, bref
    for _, m in pairs(at) do
      local d0 = PD(ref, m)
      local dd = d0
      for _, p in ipairs(stops) do
        local d2 = PD(p, m)
        if d2 and (not dd or d2 < dd) then dd = d2 end
      end
      if dd and (not bd or dd < bd) then best, bd, bref = m, dd, d0 end
    end
    if best then return best, bref or bd end
  end
  local m, d = nearestService(ref, function(n) return teaches(n.id) end)
  if m then return m, d end
  local best, bd
  for id, e in pairs(MASTERS) do
    local teaches = false
    for _, s in ipairs(e[5]) do if s == sub then teaches = true end end
    local x, y = Nodes.MasterSpot(id)
    if teaches and x and MASTER_SIDE[e[2]] == sd then
      local p = { map = e[2], x = x, y = y }
      local dd = PD(ref, p)
      if dd and (not bd or dd < bd) then best, bd = { npc = id, name = e[1], map = e[2], x = x, y = y }, dd end
    end
  end
  return best, bd
end

-- The vendor of a candidate by the master's city or where the plan plays: {npc, name, map, x, y} or nil.
local function vendorFor(c, refs)
  local set = {}
  for _, v in ipairs(c.vendors or {}) do if type(v) == "number" then set[v] = true end end
  for _, ref in ipairs(refs) do
    local v, d = nearestService(ref, function(n) return set[n.id] == true end)
    if not v then
      local h = help()
      if h and h.nearestOf then
        local p, dd = h.nearestOf({ c.vendors }, ref)
        if p and p.npc then v, d = { npc = p.npc, map = p.map, x = p.x, y = p.y }, dd end
      end
    end
    if v and d and d <= K.VENDOR_YD then return v end
  end
  return nil
end

local function money(c)
  local B = DR.Budget
  if B and B.Money then return B.Money(c) end
  return tostring(floor(tonumber(c) or 0)) .. "c"
end

-- #159: what a weapon saves over WEAPON_LEVELS levels from the stop on: until the skill is up (Nodes.SkillUp) its DPS
-- part lands at the time-weighted share below the cap, after that at full worth. Returns the seconds saved (negative:
-- it costs), the kill speed during and after the skill-up, the skill-up's play seconds.
function Nodes.WeaponSaving(c, level)
  local fight, mbar = Nodes.SkillUp(level, c.ranged)
  local play = fight / K.FIGHT_SHARE
  local horizon = levelSec(level) * K.WEAPON_LEVELS
  local wt = c.share / max(0.001, min(1, c.gain)) -- the class's weight of this slot in a kill
  local full = c.share / (1 + c.share) -- a kill takes 1 / (1 + share) of the time
  local gEff = (1 + c.gain) * (1 - (c.dpsPart or 1) * (1 - mbar)) - 1 -- the loadout's gain while the skill is low
  local sEff = max(K.SHARE_LOW, wt * min(1, gEff))
  local early = sEff / (1 + sEff)
  local tu = min(play, horizon)
  return full * (horizon - tu) + early * tu, early, full, play
end

function Nodes.Weapon(P)
  local env = P.env
  local level = env.level
  local ref = env.anchor or env.here
  local me = mine()
  local list = Nodes.WeaponCands(P, me)
  if #list == 0 then return skip(P, "weapon", "no unlearned weapon worth more than the one you use") end
  local cash = DR.Num and DR.Num(GetMoney) or nil
  local held = 0 -- the plan's other buys (supplies, the class trainer) come first
  local stops = {}
  for _, it in ipairs(P.seq) do
    local c = type(it.s) == "table" and it.s.node and tonumber(it.s.cost) or nil
    if c and c > 0 then held = held + c end
    if it.pos and not it.run then stops[#stops + 1] = it.pos end
  end
  local cps = copperPerSec(level)
  local masters = {}
  local best, why
  for i = 1, min(#list, K.WEAPON_CANDS) do
    local c = list[i]
    local m = masters[c.sub]
    if m == nil then m = Nodes.Master(c.sub, ref, stops) or false; masters[c.sub] = m end
    local v = (m and c.src == "vendor") and vendorFor(c, { m, ref }) or nil
    if not m then
      why = why or ("no weapon master known for " .. c.skill)
    elseif c.src == "vendor" and not v then
      why = why or format("no vendor of %s near the plan", tostring(c.name))
    else
      local fee = feeFor(c.skill)
      local copper = fee + (c.price or 0)
      if cash and copper > cash - held then
        why = why or format("%s for %s: %s, you have %s to spare", c.skill, tostring(c.name), money(copper),
          money(max(0, cash - held)))
      else
        -- the fee at your time's value; a one-off you can well afford (twice over) costs at most FEE_CAP s
        local feeSec = fee / cps
        if cash and cash - held >= 2 * copper then feeSec = min(K.FEE_CAP, feeSec) end
        local sec = K.WEAPON_SEC + feeSec + (c.price or 0) / cps
          + (c.src == "vendor" and K.BUY_SEC or 0) + (c.src == "ah" and K.AH_SEC or 0)
        local saving, early, full, play = Nodes.WeaponSaving(c, level)
        local net = saving - sec
        if saving <= 0 then -- never pays back in WEAPON_LEVELS levels; else P:Try weighs the stop, the trip included
          why = why or format("%s for %s: the skill-up from 1 to %d (~%s of play, weaker until then) costs more than "
            .. "it gains", c.skill, tostring(c.name), 5 * level, mins(play))
        elseif not best or net > best.net then
          best = { c = c, m = m, v = v, fee = fee, copper = copper, sec = sec, speed = max(0, early), full = full,
            saving = saving, play = play, net = net }
        end
      end
    end
  end
  if not best then return skip(P, "weapon", why or "no weapon master known") end
  local c, m, speed, w = best.c, best.m, best.speed, best.sec
  local where = mapName(m.map) or "town"
  local pct = floor(c.gain * 100 + 0.5)
  local than = tostring(c.than or "one you use")
  local s = { type = "TRAIN", node = "weapon", npc = m.npc, name = m.name, map = m.map, x = m.x, y = m.y,
    weapon = c.sub, skill = c.skill, item = c.item, src = c.src, fee = best.fee, price = c.price, cost = best.copper,
    minutes = floor(w / 6 + 0.5) / 10, speed = speed, v = floor(best.saving + 0.5) }
  -- (C2) its value: the quicker kills past the skill-up over WEAPON_LEVELS levels; the fee and the price are on its
  -- clock (w, at your time's value), so they are not in v again (D6)
  s.vp = { weapon = s.v }
  -- #159: "[Train] Polearms at Woo Ping for Gutrender" on the step rows, the why on hover
  s.title = format("%s at %s for %s", c.skill, tostring(m.name), tostring(c.name))
  local learn = format("learn %s at %s (%s)", c.skill, tostring(m.name), where)
  local worth = format("worth %d%% more than the %s", pct, than)
  local from
  if c.src == "quest" then
    s.quest = c.q
    from = format("reward of %s", tostring(c.quest or "the quest"))
    s.note = format("Learn %s after %s: its reward %s is %s", c.skill, tostring(c.quest or "the quest"), c.name, worth)
    s.line = format("Learn %s at %s (%s) after %s: its reward %s is %s", c.skill, tostring(m.name), where,
      tostring(c.quest or "the quest"), c.name, worth)
  elseif c.src == "vendor" then
    local h = help()
    local vn = best.v.name or (h and h.qget and h.qget("NpcDB", best.v.npc, "name")) or "the vendor"
    s.buyFrom = { npc = best.v.npc, name = vn, map = best.v.map, x = best.v.x, y = best.v.y }
    from = format("%s sells it (%s)", tostring(vn), money(c.price))
    s.note = format("Buy %s at %s (%s) and learn %s: %s", c.name, tostring(vn), money(c.price), c.skill, worth)
    s.line = format("Buy %s at %s (%s) and %s: %s", c.name, tostring(vn), money(c.price), learn, worth)
  elseif c.src == "ah" then
    from = format("auction house (~%s)", money(c.price))
    s.note = format("Buy %s on the auction house (~%s) and learn %s: %s", c.name, money(c.price), c.skill, worth)
    s.line = format("Buy %s on the auction house (~%s) and %s: %s", c.name, money(c.price), learn, worth)
  else
    from = "in your bags"
    s.note = format("Learn %s: your %s is %s", c.skill, c.name, worth)
    s.line = format("Learn %s at %s (%s): your %s is %s", c.skill, tostring(m.name), where, c.name, worth)
  end
  s.hover = {
    { title = format("Why: %s for %s", c.skill, tostring(c.name)) },
    { "Weapon", format("%s (%s%s, %.1f DPS)", tostring(c.name), from, c.two and ", two-handed" or "", c.dps or 0) },
    { "Over", tostring(c.over or c.than or "what you use") },
    { "Worth", format("+%d%% at your gear weights (DPS and stats%s)", pct, c.two and ", the off-hand given up" or "") },
    { "Skill-up", format("1 to %d: ~%s of play, weaker swings until then", 5 * level, mins(best.play)) },
    { "Fee", money(best.fee) .. (c.price and (" + " .. money(c.price)) or "") },
    { "Saves", format("~%s over %d levels, after the skill-up", mins(best.saving), K.WEAPON_LEVELS) },
  }
  P:Try({ s = s, pos = s, w = w, x = 0, v = s.v, vp = s.vp, speed = speed, node = "weapon" }, "the weapon master", false, c.lo)
end

-- The gold the plan has spoken for (#146): the weapon master's fee and price, the class trainer's spells and the node
-- steps' supplies (s.cost); DR.Spendable() is your money less it.
-- Total copper, {{text, cost, node}} of the node steps from the current one on (Nav.steps, DingRushLog.nav.step)
function Nodes.Reserve(N)
  N = N or DR.Nav
  local steps = N and N.steps
  if type(steps) ~= "table" then return 0, {} end
  local n = DingRushLog and DingRushLog.nav
  local i0 = n and tonumber(n.step) or 1
  local total, parts = 0, {}
  for i = max(1, i0), #steps do
    local s = steps[i]
    local c = type(s) == "table" and s.node and tonumber(s.cost) or nil
    if c and c > 0 then
      total = total + c
      parts[#parts + 1] = { text = Nodes.Line(s), cost = c, node = s.node }
    end
  end
  return total, parts
end

-- your money less what the plan ahead has spoken for (never below 0)
function DR.Spendable(have)
  have = tonumber(have) or (DR.Num and DR.Num(GetMoney)) or 0
  return max(0, have - (Nodes.Reserve()))
end

-- The budget line's reserve: {text, short, color, total, have, parts} or nil (nothing planned to buy).
function Nodes.ReserveLine(have)
  local total, parts = Nodes.Reserve()
  if total <= 0 then return nil end
  have = tonumber(have) or (DR.Num and DR.Num(GetMoney)) or nil
  local first = parts[1]
  local what = #parts == 1 and first.text or format("%d planned buys, first: %s", #parts, first.text)
  local out = { total = total, have = have, parts = parts, color = "d8d0a0" }
  out.short = "Keep " .. money(total)
  out.text = format("Keep %s for %s", money(total), what)
  if have and have >= total then
    out.text, out.color = out.text .. " \194\183 you have it", "a0d8a0"
  elseif have then
    out.text, out.color = out.text .. format(" \194\183 ~%s to go", money(total - have)), "ffb060"
  end
  return out
end

