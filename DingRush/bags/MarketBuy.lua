-- DingRush market buys (#248, #115 item 11): the set pieces worth buying on the auction house, the verdict against
-- the gold in hand, and the buy errands an alt runs for a main (the bank ledger's kind "buy": asked -> mailed -> done).
-- Nodes.Market (route/nav/NodesStops.lua) puts the buys on the AH stop or on the alt's mailbox stop; nothing here buys.
local _, DR = ...
local M = DR.Market
local format, floor, max, min = string.format, math.floor, math.max, math.min
local tonumber, tostring, type, ipairs, pairs, pcall = tonumber, tostring, type, ipairs, pairs, pcall

M.BK = {
  GEAR_LEVELS = 2,   -- a piece's gain counts over this many levels of play (the plan's estimate; ESTIMATE)
  BUY_SEC = 10,      -- each buyout at the AH (ESTIMATE)
  SCAN_MS = 2,       -- the candidates job's slice
  SOON_SEC = 2,      -- a change starts the job this much later
  BAG_SEC = 60,      -- a bag change reads the sets again at most this often (the set state counts the bags)
  PRICE_SEC = 600,   -- and the prices at least this often
  STAGE_PICK_SEC = 15, -- #483: a staged item's share of the mailbox stop (ESTIMATE)
  STAGE_SHARE = 0.5,   -- #483: a staged item's share of the helper's log-over (ESTIMATE)
  WEAPON_AHEAD = 1,    -- #483: a bought weapon may need this many levels more than you have (worn by the time it arrives; ESTIMATE)
  STAGE_WAIT = 3600,   -- #483: an errand asked this long ago and not mailed: the helper can't fill it
}
local BK = M.BK

local num = DR.U.num
local money = M.Money
local itemCount = M.ItemCount
local EMPTY = {}
local function clockMs() return debugprofilestop and debugprofilestop() or nil end
local function now() return time and time() or 0 end
local function mins(sec)
  sec = tonumber(sec) or 0
  if sec < 90 then return format("%d s", max(1, floor(sec + 0.5))) end
  if sec < 5400 then return format("%d min", floor(sec / 60 + 0.5)) end
  return format("%.1f h", sec / 3600)
end
M.Mins = mins
local function me() local B = DR.Bank return B and B.Me and B.Me() or nil end
-- #1257: an errand this character asked (mineE) or is to run (toMe): its name and its name tag, not the name alone
local function mineE(e) local B = DR.Bank return B and B.IsMe and B.IsMe(e.from, e.fromTag) or false end
local function toMe(e) local B = DR.Bank return B and B.IsMe and B.IsMe(e.to, e.toTag) or false end
-- the bank ledger of this world and faction, read only (a plan build asks: it writes nothing)
local function ledger()
  local B = DR.Bank
  local b = type(DingRushDB) == "table" and DingRushDB.bank or nil
  if not (B and B.Key and type(b) == "table" and type(b.ledger) == "table") then return EMPTY end
  local ok, k = pcall(B.Key)
  local L = ok and b.ledger[k] or nil
  return type(L) == "table" and L or EMPTY
end
local function cps(level)
  local N = DR.Nodes
  local f = N and N._ and N._.copperPerSec
  return (f and f(level)) or (DR.Plan.CopperPerSec(level, "nodes")) -- (#262: the node builders' group)
end
local myLevel = DR.U.level

-- An armour or weapon slot's inventory slots. Candidates: the missing pieces of the sets you collect, bind on equip, priced on the AH.
local EQUIP = DR.Names.LOC_SLOTS
M.EQUIP = EQUIP

local function scoreOf(link)
  local L = DR.Live
  if not (L and L.GearScore and link) then return 0 end
  local ok, v = pcall(L.GearScore, L, link)
  return ok and tonumber(v) or 0
end

-- the worn items' scores by slot and their sum (read once per job)
function M.WornScores()
  local by, total = {}, 0
  for slot = 1, 18 do
    local link = GetInventoryItemLink and GetInventoryItemLink("player", slot)
    if link then
      local sc = scoreOf(link)
      by[slot] = sc
      total = total + sc
    end
  end
  return by, total
end

-- The piece's share of what you wear: (its score - the weakest worn score of its slots) / the sum of the worn scores.
-- nil when its score is not known yet (an item not cached: GET_ITEM_INFO_RECEIVED reads it again).
function M.Share(id, worn, total)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  local ok, _, _, _, loc = false, nil, nil, nil, nil
  if f then ok, _, _, _, loc = pcall(f, id) end
  local slots = ok and EQUIP[loc] or nil
  if not slots then return nil end
  local sc = scoreOf("item:" .. tostring(id))
  if not sc or sc <= 0 then return nil end
  local weak
  for _, s in ipairs(slots) do
    local w = worn[s] or 0
    if not weak or w < weak then weak = w end
  end
  return (sc - (weak or 0)) / max(1, total or 0), sc, loc
end

local function priced() return M.Priced and M.Priced() end
local function ahLowest(id)
  local C = DR.Craft
  if not (C and C.AHLowest) then return nil end
  local ok, v = pcall(C.AHLowest, id)
  v = ok and tonumber(v) or nil
  return v and v > 0 and v or nil
end

-- One set's candidates (D.SetState): the pieces still missing, or held by an alt, bind on equip, for your level and
-- armour; with an AH price. -> list (appended to out), whether a score was not known yet
function M.SetCands(D, setId, level, worn, total, out)
  local st = D.SetState(setId)
  if not (st and (st.have or 0) >= 1) then return false end
  local unknown = false
  for _, p in ipairs(st.pieces or EMPTY) do
    if (p.state == "missing" or p.state == "alt") and p.bind == 2 and (not p.req or p.req <= level)
      and (not D.ArmorFits or D.ArmorFits(p.item)) then
      local price = ahLowest(p.item)
      if price then
        local e = { id = p.item, name = p.name or ("item " .. tostring(p.item)), set = st.name, have = st.have,
          total = st.total, price = price, state = p.state, who = p.who }
        if p.state == "alt" then
          out[#out + 1] = e
        else
          local share, sc = M.Share(p.item, worn, total)
          if share then e.share, e.score = share, sc; out[#out + 1] = e else unknown = true end
        end
      end
    end
  end
  return unknown
end

-- #483: the weapons of a skill you know, bind on equip and on the AH, that the gear score says beat the worn ones; the helper's
-- errand is priced in BuyVerdict (-> whether the index was not read; "more" while the index read is unfinished, "combat" deferred)
function M.WeaponCands(level, worn, total, out, stop)
  local N = DR.Nodes
  if not (N and N.Mine and N.WeaponIndexStep and N.WeaponKnows) then return false end
  if not (M.BuyAlt and M.BuyAlt()) then return false end
  if InCombatLockdown and InCombatLockdown() then return "combat" end
  local me = N.Mine()
  local unknown = false
  local list = N.WeaponIndexStep(level, me.can, stop)
  if not list then return "more" end
  for _, e in ipairs(list) do
    if e.req <= level + BK.WEAPON_AHEAD and N.WeaponKnows(e.sub) then
      local price = ahLowest(e.id)
      if price then
        local share, sc, loc = M.Share(e.id, worn, total)
        if share and share > 0 then
          out[#out + 1] = { id = e.id, name = e.name or ("item " .. tostring(e.id)), price = price, share = share, score = sc,
            weapon = true, loc = loc, state = "missing" }
        elseif not share then unknown = true end
      end
    end
  end
  return unknown
end

M.buys, M.bjob, M.bqueued, M.bdirty, M.bscans = nil, nil, false, 0, 0
local function buyKey()
  local G = DR.Gen
  local epoch = floor((GetTime and GetTime() or 0) / BK.PRICE_SEC)
  return (G and G.Key and G.Key("equip", "level") or "0") .. ":" .. M.bdirty .. ":" .. epoch
end
function M.BuyDirty() M.bdirty = M.bdirty + 1 end

-- The candidates as last read, or nil before the first read; never builds (a stale list queues the job).
function M.BuysCached()
  if not priced() then return EMPTY end
  local c = M.buys
  if not (c and c.key == buyKey()) then M.BuyStart() end
  return c and c.list or nil
end

function M.BuyStart(delay)
  if M.bqueued or not (C_Timer and C_Timer.After) then return end
  M.bqueued = true
  local function go() M.bqueued = false; M.BuyStep() end
  C_Timer.After(delay or 0, DR.Safe and DR.Safe("market buys", go) or go)
end

-- One slice: the sets from where it stopped (D.scope set, so the worn items are read once per job).
function M.BuyStep()
  if not priced() then M.bjob = nil return end
  local R, D = DR.Replan, DR.Dungeon
  if R and R.InPlan and R.InPlan() then return M.BuyStart(BK.SOON_SEC) end -- (never inside a plan's coroutine)
  local key = buyKey()
  local job = M.bjob
  if not job and M.buys and M.buys.key == key then return end
  local data = D and D.Data and D.SetState and D.Data()
  if not (type(data) == "table" and type(data.sets) == "table") then
    M.bjob, M.buys = nil, { key = key, list = {} }
    return
  end
  if not (job and job.key == key) then
    local ids = {}
    for id in pairs(data.sets) do ids[#ids + 1] = id end
    table.sort(ids)
    local worn, total = M.WornScores()
    job = { key = key, i = 1, ids = ids, list = {}, worn = worn, total = total, scope = {}, level = myLevel() }
    M.bjob = job
  end
  local was = D.scope
  D.scope = job.scope
  local t0 = clockMs()
  local ok, err = pcall(function()
    while job.i <= #job.ids do
      local id = job.ids[job.i]
      job.i = job.i + 1
      M.bscans = M.bscans + 1
      if M.SetCands(D, id, job.level, job.worn, job.total, job.list) then job.unknown = true end
      local t1 = clockMs()
      if t0 and t1 and t1 - t0 >= BK.SCAN_MS and job.i <= #job.ids then return "more" end
    end
  end)
  D.scope = was
  if not ok then
    M.bjob = nil
    if DR.Error then DR:Error("market buys", err) end
    return
  end
  if job.i <= #job.ids then return M.BuyStart() end
  if not job.wdone then
    local t1 = clockMs()
    local okW, unk = pcall(M.WeaponCands, job.level, job.worn, job.total, job.list,
      function() local t2 = clockMs(); return t1 and t2 and t2 - t1 >= BK.SCAN_MS end)
    if okW and unk == "more" then return M.BuyStart() end
    if okW and unk == "combat" then return M.BuyStart(BK.SOON_SEC) end
    job.wdone = true
    if okW and unk then job.unknown = true end
  end
  table.sort(job.list, function(a, b) return (a.share or -1) > (b.share or -1) end)
  M.bjob = nil
  M.buys = { key = key, list = job.list, unknown = job.unknown }
end

if DR.On then
  local function soon() if priced() then M.BuyStart(BK.SOON_SEC) end end
  M.bagT = -BK.BAG_SEC
  DR:On("BAG_UPDATE_DELAYED", function()
    local t = GetTime and GetTime() or 0
    if t - M.bagT < BK.BAG_SEC then return end
    M.bagT = t
    M.BuyDirty()
    soon()
  end)
  DR:On("PLAYER_EQUIPMENT_CHANGED", soon)
  DR:On("PLAYER_LEVEL_UP", soon)
  -- a piece whose score was not known: read again once the client has it
  DR:On("GET_ITEM_INFO_RECEIVED", function()
    if M.buys and M.buys.unknown and not M.bqueued then M.BuyDirty(); soon() end
  end)
end

-- Affordability first (a set piece you can afford is advised), the time-value numbers beside it; only gold in hand counts.
-- The seconds a piece saves: its share of what you wear x the fight's share of play x GEAR_LEVELS levels of play
function M.BuyGain(b, level)
  local N = DR.Nodes
  local fight = (N and N.K or DR.Train.K).FIGHT_SHARE
  return max(0, tonumber(b and b.share) or 0) * fight * DR.Value.LevelSec(level) * BK.GEAR_LEVELS
end

-- b: a candidate; budget: copper to spare (in hand, less what the plan holds); c: copper per second.
-- -> {verdict = "buy" | "skip" | "mail", why, gainSec, priceSec, feeSec, net}
function M.BuyVerdict(b, budget, c, level)
  if b.state == "alt" then
    return { verdict = "mail", why = format("%s has it: mail it over", tostring(b.who or "an alt")) }
  end
  budget = max(0, tonumber(budget) or 0)
  local N = DR.Nodes
  local cap = N and N.K and N.K.FEE_CAP or 120
  local gainSec = M.BuyGain(b, level)
  local priceSec = b.price / max(1e-6, c)
  -- the weapon master's rule: a one-off you can well afford (twice over) costs at most FEE_CAP seconds
  local feeSec = budget >= 2 * b.price and min(cap, priceSec) or priceSec
  local out = { gainSec = gainSec, priceSec = priceSec, feeSec = feeSec, net = gainSec - feeSec }
  local numbers = format("saves ~%s of play over %d levels; its gold is ~%s of play at your time's value", mins(gainSec),
    BK.GEAR_LEVELS, mins(priceSec))
  out.numbers = numbers
  if b.weapon then -- #483: the saving must beat the helper's errand (the gold is priced below, never a switch)
    local errand = M.ErrandSec()
    if gainSec <= errand then
      out.verdict, out.why = "skip", format("saves ~%s, the helper's errand costs ~%s", mins(gainSec), mins(errand))
      return out
    end
  end
  if b.weapon and out.net <= 0 then -- #778: a weapon that costs more time in gold than it saves is never advised
    out.verdict, out.why = "skip", format("saves ~%s, its gold is ~%s of play", mins(gainSec), mins(feeSec))
    return out
  end
  if b.price > budget then
    out.verdict = "skip"
    out.why = format("can't afford (%s to spare, it costs %s)", money(budget), money(b.price))
    return out
  end
  out.verdict = "buy"
  out.why = b.weapon and format("a weapon upgrade, you can afford it (%s of %s to spare)", money(b.price), money(budget))
    or format("piece %d of %d of %s, you can afford it (%s of %s to spare)", (b.have or 0) + 1, b.total or 0,
      tostring(b.set or "the set"), money(b.price), money(budget))
  return out
end

-- The buys that go on a stop: the candidates with verdict "buy" within the budget (it shrinks with each), the best share
-- first; pieces an alt holds are never bought. -> list ({id, name, price, gainSec, feeSec, net, why}), total price, value
-- (seconds: each buy's net when it saves more than its gold, else 0)
function M.BuyPlan(cands, budget, level)
  local out, total, value = {}, 0, 0
  local c = cps(level)
  -- #778: a slot takes one weapon (a one-hand slot pair two): the best by its net, each measured against the worn one
  local keep, best = {}, {}
  for i, b in ipairs(cands or EMPTY) do
    if b.weapon and b.state ~= "alt" then
      local v = M.BuyVerdict(b, budget or 0, c, level)
      if v.verdict == "buy" then
        local g = best[b.loc or b.id] or {}
        best[b.loc or b.id] = g
        g[#g + 1] = { i = i, net = v.net }
      end
    end
  end
  for loc, g in pairs(best) do
    table.sort(g, function(x, y) return x.net > y.net or (x.net == y.net and x.i < y.i) end)
    for k = 1, #(EQUIP[loc] or EMPTY) > 0 and #EQUIP[loc] or 1 do
      if g[k] then keep[g[k].i] = true end
    end
  end
  for i, b in ipairs(cands or EMPTY) do
    if b.state ~= "alt" and (not b.weapon or keep[i]) then
      local v = M.BuyVerdict(b, (budget or 0) - total, c, level)
      if v.verdict == "buy" then
        out[#out + 1] = { id = b.id, name = b.name, weapon = b.weapon, price = b.price, gainSec = floor(v.gainSec + 0.5),
          feeSec = floor(v.feeSec + 0.5), net = floor(v.net + 0.5), why = v.why, numbers = v.numbers, want = itemCount(b.id) + 1 }
        total = total + b.price
        value = value + max(0, v.net)
      end
    end
  end
  return out, total, floor(value + 0.5)
end

-- The alt that buys for you when no sale picks one: the first that posts (the bank alt is listed first), with its gold
-- as last seen (AltMail.Alts' money).
function M.BuyAlt()
  local AM = DR.AltMail
  if not (AM and AM.Alts and AM.Kinds) then return nil end
  for _, a in ipairs(AM.Alts()) do
    if AM.Kinds(a).post then return a end
  end
  return nil
end

-- "Scarlet Gauntlets (4g 50s), Scarlet Boots (9g)"
function M.BuyNames(buys)
  local parts = {}
  for i, b in ipairs(buys or EMPTY) do
    if i > (M.K.NAMES or 2) then parts[#parts + 1] = format("+%d more", #buys - (M.K.NAMES or 2)) break end
    parts[#parts + 1] = format("%s (%s)", tostring(b.name), money(b.price))
  end
  return (table.concat(parts, ", "):gsub(", (%+%d+ more)$", " %1"))
end

-- Buy errands: asked (the main's alt stop), mailed (the alt's letter), done (in the bags).
-- On the main, when its alt stop with buys is done (the mailbox closed, or the logout to the alt): one errand each.
function M.Ask(s)
  local B = DR.Bank
  local a = type(s) == "table" and type(s.alt) == "table" and s.alt or nil
  if not (a and type(a.buys) == "table" and #a.buys > 0 and B and B.AddBuy) then return 0 end
  local n, names = 0, {}
  for _, b in ipairs(a.buys) do
    local e = B:AddBuy({ id = b.id, name = b.name, from = me(), fromTag = B.Tag(), to = a.to, max = b.price,
      gain = b.gainSec, have0 = itemCount(b.id), n = b.n, q = b.q })
    if e and e.state == "asked" and not e.said then
      e.said = true
      n = n + 1
      names[#names + 1] = format("%s (up to %s)", tostring(b.name), money(b.price))
    end
  end
  if n > 0 and DR.Print then
    -- (#1257: my address as the helper types it: "Name-Tag" when its tag is another)
    local _, toTag = B.Split(a.to)
    local mine = (toTag and B.Tag()) and (tostring(me()) .. "-" .. B.Tag()) or tostring(me())
    DR.Print(format("On %s: buy %s and mail it to %s", tostring(a.to), table.concat(names, ", "), mine))
  end
  return n
end

-- the alt stop's buys all asked (an open or finished errand in the ledger)
function M.Asked(buys)
  for _, b in ipairs(buys or EMPTY) do
    local found = false
    for _, e in ipairs(ledger()) do
      if e.kind == "buy" and e.id == b.id and mineE(e) then found = true break end
    end
    if not found then return false end
  end
  return true
end

-- #1421: an alt's stop with nothing to mail and nothing to take, only pieces the alt buys: asked, never walked to
function M.AskOnly(s)
  local a = type(s) == "table" and s.type == "MAIL" and not s.take and not s.mailAlso and s.alt
  return type(a) == "table" and not a.fold and type(a.buys) == "table" and #a.buys > 0 and #(a.ids or EMPTY) == 0
end

-- #1421: the buys (BuyPlan's rows, their value) without those an open errand already asks for -> rows, value
function M.NotAsked(buys, value)
  local open, out = {}, {}
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and (e.state == "asked" or e.state == "mailed") and mineE(e) then open[e.id] = true end
  end
  for _, b in ipairs(buys or EMPTY) do
    if open[b.id] then value = value - (tonumber(b.net) or 0) else out[#out + 1] = b end
  end
  return out, max(0, value)
end

-- On an alt: what the mains asked it to buy (open errands), {entry}
function M.ErrandsHere()
  local out = {}
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and e.state == "asked" and toMe(e) then out[#out + 1] = e end
  end
  return out
end

-- the chat lines at the alt's login: "From Testmain-Tag: buy Scarlet Gauntlets (up to 4g 50s) and mail it to Testmain-Tag"
-- (#1257: the tag when it is not this character's own; an older errand whose name several share lists their tags)
function M.LoginLines()
  local lines, B = {}, DR.Bank
  for _, e in ipairs(M.ErrandsHere()) do
    local name, tag, several = B.Asker(e)
    local who = tostring(B.Addr(name, tag))
    local from = who
    if several then
      local last = several[#several]
      from = format("%s (%s or %s?)", who, table.concat(several, ", ", 1, #several - 1), last)
    end
    lines[#lines + 1] = format("From %s: buy %s%s and mail it %s", from, tostring(e.name or e.id),
      e.max and (" (up to " .. money(e.max) .. ")") or "", several and "back" or ("to " .. who))
  end
  return lines
end

-- RecorderAdvice's SendMail hook (any letter, ours or TSM's): the items going to `to`; MAIL_SEND_SUCCESS confirms
function M.NoteSend(to, items)
  local ids = {}
  for _, it in ipairs(type(items) == "table" and items or EMPTY) do
    if it.id then ids[tonumber(it.id)] = true end
  end
  M.sending = next(ids) and { to = to, ids = ids } or nil
end
function M.SendOk()
  local s = M.sending
  M.sending = nil
  if not s then return 0 end
  local n, B = 0, DR.Bank
  local to, tag = B.Split(s.to) -- (#1257: a bare receiver is under this character's own tag)
  tag = tag or B.Tag()
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and e.state == "asked" and toMe(e) and s.ids[e.id] and e.from == to
      and (e.fromTag == nil or tag == nil or e.fromTag == tag) then
      e.state, e.mailT = "mailed", now()
      n = n + 1
    end
  end
  return n
end

-- On the main: an errand is done once the item came into the bags (taken from the mail, or bought in person)
function M.BuyCheck()
  local n = 0
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and mineE(e) and (e.state == "asked" or e.state == "mailed")
      and itemCount(e.id) >= (tonumber(e.have0) or 0) + (tonumber(e.n) or 1) then
      e.state, e.doneT = "done", now()
      n = n + 1
    end
  end
  return n
end

-- On the main: the errands an alt has mailed (they wait in the mailbox): {id, name, to, gain, have0}
function M.MailedBuys()
  local out = {}
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and e.state == "mailed" and mineE(e) then out[#out + 1] = e end
  end
  return out
end

if DR.On then
  DR:On("MAIL_SEND_SUCCESS", function() pcall(M.SendOk) end)
  DR:On("MAIL_FAILED", function() M.sending = nil end)
  -- (a timer that never came, a test's clock or a reload, must not block the check for good: Account's soon rule)
  local checkT
  DR:On("BAG_UPDATE_DELAYED", function()
    local t = GetTime and GetTime() or 0
    if (checkT and t - checkT < 3) or not (C_Timer and C_Timer.After) then return end
    checkT = t
    C_Timer.After(1, DR.Safe and DR.Safe("market errands", function() checkT = nil; M.BuyCheck() end)
      or function() checkT = nil end)
  end)
  -- the logout to the alt asks it too (an alt stop with buys only has nothing to mail)
  DR:On("PLAYER_LOGOUT", function()
    local N = DR.Nav
    local s = N and N.Current and N:Current()
    if type(s) == "table" and s.type == "MAIL" then pcall(M.Ask, s) end
  end)
end

-- #483: a quest's ordinary item the helper (M.BuyAlt) buys and mails ahead when that costs less than farming it.
-- ReplanSpot asks M.Stage; Nodes.Market puts the staged items on the helper's mailbox stop (M.StagedIn, the #248 errand).
M.stage = {} -- [q] = {[item] = entry}: the last verdicts that staged

-- the main's latest errand for item, else nil
local function errandOf(id)
  local found
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and e.id == id and mineE(e) then found = e end
  end
  return found
end
local function cantFill(e)
  if e.state == "failed" then return true end
  return e.state == "asked" and now() - (tonumber(e.t) or now()) > BK.STAGE_WAIT
end

-- The seconds of one buy errand for the main: the pick-up at the mailbox and the helper's share of its log-over
function M.ErrandSec()
  local AM = DR.AltMail
  return BK.STAGE_PICK_SEC + ((AM and AM.SwitchSec and AM.SwitchSec()) or 0) * BK.STAGE_SHARE
end

-- #483: the seconds one food (#554: or potion) costs the main when the helper buys a stack and mails it, or nil
-- when no helper is set up or its gold is short of the stack at copper each
function M.FoodMailSec(copper, stack)
  stack = max(1, tonumber(stack) or 1)
  local alt = M.BuyAlt and M.BuyAlt()
  if not (alt and (tonumber(alt.money) or 0) >= (tonumber(copper) or 0) * stack) then return nil end
  return M.ErrandSec() / stack
end

-- A staged buy's seconds: its gold at your time's value, the pick-up and the helper's share of its log-over.
function M.StageSec(price, n, level)
  local AM = DR.AltMail
  local sw = AM and AM.SwitchSec and AM.SwitchSec() or 0
  return (tonumber(price) or 0) * (n or 1) / max(1e-6, cps(level)) + BK.STAGE_PICK_SEC + sw * BK.STAGE_SHARE
end

-- n of item (name) for quest q, farmSec its farm's seconds -> {id, q, n, price, sec, farmSec, pick} when buying costs less, else
-- nil (no AH price, a quest item, no helper or its gold short, an errand it couldn't fill: the plan farms it).
function M.Stage(q, id, n, farmSec, level, name)
  id, n = tonumber(id), max(1, floor((tonumber(n) or 1) + 0.5))
  local byQ = M.stage[q]
  if byQ then byQ[id] = nil end
  if not (id and priced()) then return nil end
  local e = errandOf(id)
  if e and cantFill(e) then return nil end
  local pick = BK.STAGE_PICK_SEC + ((DR.AltMail and DR.AltMail.SwitchSec and DR.AltMail.SwitchSec()) or 0) * BK.STAGE_SHARE
  local st
  if e and e.state == "mailed" then
    st = { id = id, q = q, n = n, price = 0, sec = BK.STAGE_PICK_SEC, farmSec = farmSec, pick = 0, sent = true, name = name }
  else
    local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local ok, _, _, _, _, _, cls = false, nil, nil, nil, nil, nil, nil
    if f then ok, _, _, _, _, _, cls = pcall(f, id) end
    if ok and cls == 12 then return nil end -- (quest class: bound, never on the AH)
    local price = ahLowest(id)
    local alt = price and M.BuyAlt and M.BuyAlt()
    if not (alt and (tonumber(alt.money) or 0) >= price * n) then return nil end
    local sec = M.StageSec(price, n, level)
    local open = e and e.state == "asked"
    if not open and sec >= (tonumber(farmSec) or 0) then return nil end
    st = { id = id, q = q, n = n, price = price, sec = sec, farmSec = farmSec, pick = pick, sent = open or nil, name = name }
  end
  M.stage[q] = byQ or {}
  M.stage[q][id] = st
  return st
end

-- The staged items of the plan's hand-ins (seq: P.seq) not asked yet, as buy rows for the helper's stop; value: the
-- seconds they save plus the stop's time their quests already paid. -> rows, value
function M.StagedIn(seq)
  local out, value, seen = {}, 0, {}
  for _, it in ipairs(seq or EMPTY) do
    local s = type(it) == "table" and it.s
    local byQ = type(s) == "table" and s.type == "TURNIN" and M.stage[s.q]
    for id, st in pairs(byQ or EMPTY) do
      if not st.sent and not seen[id] then
        seen[id] = true
        local save = max(0, (tonumber(st.farmSec) or 0) - st.sec)
        out[#out + 1] = { id = id, q = s.q, n = st.n, name = st.name or ("item " .. tostring(id)), price = st.price * st.n, gainSec = floor(save + 0.5),
          feeSec = floor(st.sec + 0.5), net = floor(save + 0.5), want = itemCount(id) + st.n,
          why = format("quest item: %s of farming saved", mins(save)),
          numbers = format("farming ~%s, the buy ~%s of play", mins(st.farmSec or 0), mins(st.sec)) }
        value = value + save + st.pick
      end
    end
  end
  table.sort(out, function(a, b) return a.id < b.id end)
  return out, floor(value + 0.5)
end

-- #483: what the helper is to buy for you, for the Plan page: the open errands (asked, mailed) and the plan's staged items
-- not asked yet -> lines ("helper buys 3 Wolf Meat (up to 6g): asked")
function M.BuyLines()
  local out, seen = {}, {}
  local function add(e, n, st)
    out[#out + 1] = format("helper buys %s%s (up to %s): %s", n > 1 and (n .. " ") or "", tostring(e.name or ("item " .. e.id)),
      money(tonumber(e.max) or 0), st)
  end
  for _, e in ipairs(ledger()) do
    if e.kind == "buy" and mineE(e) and (e.state == "asked" or e.state == "mailed") then
      seen[e.id] = true
      add(e, tonumber(e.n) or 1, e.state == "mailed" and "mailed, waiting at your mailbox" or "asked")
    end
  end
  local ids = {}
  for _, byQ in pairs(M.stage) do
    for id, st in pairs(byQ) do
      if not (st.sent or seen[id]) then seen[id] = true; ids[#ids + 1] = st end
    end
  end
  table.sort(ids, function(a, b) return a.id < b.id end)
  for _, st in ipairs(ids) do add({ name = st.name, id = st.id, max = st.price * st.n }, st.n, "planned, asked at the helper's stop") end
  -- #554: the plan's potions, when they are on and your helper buys and mails them (Plan.Tools' source "mail")
  local Pl = DR.Plan
  local pp = Pl and Pl.Get and Pl.Get()
  local pt = type(pp) == "table" and type(pp.tools) == "table" and type(pp.tools.list) == "table" and pp.tools.list.potion
  if type(pt) == "table" and pt.on and pt.source == "mail" and pt.item and not seen[pt.item] then
    local n = DR.Model.TOOLS.POTION.stack
    add({ name = pt.name, id = pt.item, max = (tonumber(pt.price) or 0) * n }, n, "planned, a stack the helper mails ahead")
  end
  return out
end

---------------------------------------------------------------------------
-- /dr market: the sale list, the buys with their verdicts, the route's AH stop, the mail that waits, the errands
---------------------------------------------------------------------------
function M.Report()
  local lines = {}
  local function add(t) lines[#lines + 1] = t end
  if not priced() then add("market: no price source (TSM, Auctionator, Naowh, or /dr ahscan at an auction house): nothing to sell or buy on the AH") end
  local list, V = M.SalesCached()
  if list == nil then add("sell: the bags are not read yet")
  elseif #list == 0 then add("sell: nothing the auction house pays more for than a vendor")
  else add(format("sell: %s (~%s over vendoring)", M.Names(list), money(V))) end
  local level = myLevel()
  local have = DR.Num and DR.Num(GetMoney) or 0
  local spare = DR.Spendable and DR.Spendable(have) or have
  local goal, gi = 0, nil -- #779: the epic mount at 60 holds its gold first
  if DR.Plan.GoalReserve then goal, gi = DR.Plan.GoalReserve(level, spare) end
  if gi then
    add(format("goal: epic mount at 60 needs %s, ~%s earned on the way; holding %s", money(gi.need), money(gi.earn),
      money(goal)))
    spare = spare - goal
  end
  local c = cps(level)
  local cands = M.BuysCached()
  if cands == nil then add("buy: the sets are not read yet")
  elseif #cands == 0 then add("buy: no missing set piece on the AH")
  else
    for _, b in ipairs(cands) do
      local v = M.BuyVerdict(b, spare, c, level)
      add(format("%s %s (%s): %s%s", v.verdict, tostring(b.name), money(b.price), tostring(v.why),
        v.numbers and ("; " .. v.numbers) or ""))
    end
  end
  local ip = M.InPerson()
  if ip then add(format("the route's AH stop: %s (step %d)", tostring(ip.s.line or ip.s.city), ip.i)) end
  local w = M.Waiting()
  if w then add("mail waiting: " .. tostring(M.WaitingText(w))) end
  for _, l in ipairs(M.LoginLines()) do add(l) end
  return lines
end
if DR.commands then
  DR.commands.market = function() for _, l in ipairs(M.Report()) do DR.Print(l) end end
end
