-- Nodes, part 3/3 (#153): professions, Hearthstone, dungeon, town, bags, the auction house, grind, death, the entry point.
local _, DR = ...
local Nodes = DR.Nodes
local floor, max, min, ceil = math.floor, math.max, math.min, math.ceil
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tinsert = table.insert
-- #153: the earlier parts' locals (Nodes._)
local K, HEARTHSTONE, RP, help, pause = Nodes._.K, Nodes._.HEARTHSTONE, Nodes._.RP, Nodes._.help, Nodes._.pause
local travel, PD, mins, mapName = Nodes._.travel, Nodes._.PD, Nodes._.mins, Nodes._.mapName
local copperPerSec, skip, walk, Place = Nodes._.copperPerSec, Nodes._.skip, Nodes._.walk, Nodes._.Place
-- 3. Professions and patterns (#20, #124): folded into the stops the plan makes
function Nodes.Fold(P)
  local L, C, S = DR.Live, DR.Craft, DR.Supply
  local folds = {}
  local function stopNear(map, x, y)
    for _, it in ipairs(P.seq) do
      local p = it.pos
      if p and p.map == map then
        local d = PD(p, { map = map, x = x, y = y })
        if d and d <= K.FOLD_YD then return it end
      end
    end
    return nil
  end
  local function add(it, text)
    local s = it.s
    s.also = s.also or {}
    s.also[#s.also + 1] = text
    if s.node then s.note = (s.note and (s.note .. "; ") or "") .. "also " .. text end
    folds[#folds + 1] = text
  end
  if L and L.services and L.TrainMatch and C and C.MyProfessions then
    for _, p in ipairs(C.MyProfessions()) do
      local rank, cap = type(p) == "table" and tonumber(p.rank), type(p) == "table" and tonumber(p.max)
      if rank and cap and p.name and cap < 300 and rank >= cap - K.PROF_NEAR
        and (not DR.ProfWanted or DR.ProfWanted(p.name)) then
        local match = L:TrainMatch(p, true)
        local done = false
        for ui, list in pairs(L.services) do
          for _, n in ipairs(list) do
            if not done and n.trainer and match(n) then
              local it = stopNear(ui, n.x, n.y)
              if it then add(it, format("train %s at %s (rank %d of %d)", p.name, tostring(n.name), rank, cap)); done = true end
            end
          end
          pause()
        end
      end
    end
  end
  for _, e in ipairs(S and type(S.patterns) == "table" and S.patterns or {}) do
    for _, v in ipairs(type(e.vendors) == "table" and e.vendors or {}) do
      local it = v.map and stopNear(v.map, v.x, v.y)
      if it then add(it, format("buy %s at %s", tostring(e.name), tostring(v.name or "the vendor"))) break end
    end
  end
  if #folds > 0 then P.info[#P.info + 1] = { kind = "fold", text = table.concat(folds, "; "), gain = 0 } end
end

-- 4. Hearthstone and bind (#30, #114)
-- Where the Hearthstone lands and when it is ready: {map, x, y, name, cd} or nil (no stone, no bind spot).
function Nodes.HearthState()
  local N = DR.Nav
  if not (N and N.BindSpot and N.HearthCooldown) then return nil end
  local cnt = 1
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if f then
    local ok, v = pcall(f, HEARTHSTONE)
    cnt = ok and tonumber(DR.Plain(v)) or 0
  end
  if cnt <= 0 then return nil end
  local cd = N.HearthCooldown()
  if cd == nil then return nil end
  cd = DR.Moves and DR.Moves.CdAfter(cd) or cd -- #1501
  local b = N:BindSpot()
  if not (b and b.map and b.x and b.y) then return nil end
  return { map = b.map, x = b.x, y = b.y, name = b.name, cd = cd }
end

function Nodes.Hearth(P)
  local hi = P:HearthItem()
  if not hi then
    if not P.hearthUsed then skip(P, "hearth", "no Hearthstone, bind spot or cooldown known") end
    return
  end
  hi.s.line = format("Hearthstone to %s", tostring(hi.s.to or "your inn"))
  hi.s.note = "it saves the walk"
  if P:Try(hi, "the Hearthstone") then
    P.hearthUsed = true
    hi.s.note = format("saves ~%s of walking", mins(hi.s.gain or 0))
  end
end

function Nodes.Bind(P)
  local env, L = P.env, DR.Live
  local hub = env.anchor or env.here
  if not (hub and L and L.NearestInn) then return end
  local inn, d = L:NearestInn(hub.map, hub.x, hub.y)
  if not (type(inn) == "table" and d and d <= K.BIND_HUB_YD) then return skip(P, "bind", "no inn by where this plan plays") end
  local h = P.hearth
  local far = not h or not PD(h, inn) or PD(h, inn) > K.BIND_FAR_YD
  if not far then return skip(P, "bind", "your Hearthstone lands by this plan already") end
  -- after the plan's last Hearthstone (binding moves where it lands)
  local lo = 1
  for k, it in ipairs(P.seq) do if it.node == "hearth" then lo = k + 1 end end
  local value = K.BIND_SHARE * min(K.BIND_CAP, h and travel(h, inn) or K.BIND_CAP)
  local s = { type = "BIND", node = "bind", npc = inn.npc, map = inn.map, x = inn.x, y = inn.y, at = nil,
    minutes = K.BIND_SEC / 60, v = floor(value + 0.5) }
  s.vp = { bind = s.v } -- its value: the share of the Hearthstone's way back it saves
  s.note = format("this plan plays around here; your Hearthstone lands %s", h and ("in " .. tostring(h.name)) or "nowhere")
  s.line = format("Bind at %s: the Hearthstone brings you back here", tostring(inn.name or "the innkeeper"))
  P:Try({ s = s, pos = s, w = K.BIND_SEC, x = 0, v = s.v, vp = s.vp, node = "bind" }, "the bind", false, lo)
end

-- 5. Dungeon (#120)
local function groupWait()
  local fn = DR.GroupWait
  if type(fn) == "function" then
    local ok, v = pcall(fn, "dungeon")
    v = ok and tonumber(v)
    if v and v >= 0 then return v end
  end
  local D = DR.Dungeon
  local m = D and D.Wait and tonumber((D.Wait())) or nil
  if m then return m * 60 end
  local pen = RP() and RP().PEN
  return pen and pen.DUNGEON_WAIT or 900
end

function Nodes.Dungeon(P)
  local D, env, Pl = DR.Dungeon, P.env, DR.Plan and DR.Plan.NodeDungeonOff and DR.Plan -- (#628: the plan's runs)
  if not (D and D.List and D.Data and D.Data()) then return end
  if (D.State and D:State()) or (D.Here and D:Here()) then return end -- dungeon mode or inside: its own guide
  local sit = DR.Situation()
  local level = env.level
  local COST, PEN = RP().COST, RP().PEN
  local wait = sit.party and 0 or groupWait()
  local best, bestK, bestG, bestHi
  local rows = D:List(level)
  for _, r in ipairs(rows) do
    local e = r.e
    local lo, hi = tonumber(r.lo) or tonumber(e.lo), tonumber(r.hi) or tonumber(e.hi) or 60
    if e and e.map and e.x and e.y and lo and level >= lo and level <= hi and not (Pl and Pl.NodeDungeonOff(e.key)) then
      local g = r.g
      local clear = 60 * (tonumber(g and g.clear) or tonumber(e.clear) or K.DUNGEON_CLEAR)
      local mob = tonumber(g and g.mob)
      if not mob then
        local ml = max(lo, min(hi, level))
        local sec, _, xp = COST.Kill(level, ml, true, 5)
        mob = clear * K.DUNGEON_FIGHT / max(1, sec) * xp
      end
      local qxp = tonumber(r.xp) or 0
      local pen = 0
      local want = DR.DungeonWanted(e.key)
      if not want then pen = sit.party and PEN.DUNGEON_PARTY_OFF or PEN.DUNGEON_OFF
      elseif not sit.party and DR.Pref("group") == "solo" then pen = PEN.DUNGEON_SOLO end
      local quests = {}
      for _, qe in ipairs(g and type(g.quests) == "table" and g.quests or {}) do
        if qe.q and DR.Nav.InLog(qe.q) then quests[#quests + 1] = qe.q end
      end
      local s = { type = "DUNGEON", node = "dungeon", name = r.name or e.name, key = e.key, map = e.map, x = e.x, y = e.y,
        quests = #quests > 0 and quests or nil, xp = floor(mob + qxp + 0.5), minutes = floor((clear + wait + K.DUNGEON_TALK) / 6 + 0.5) / 10,
        pen = pen > 0 and pen or nil }
      local R = DR.RoleWait
      local grp = sit.party and "your group" or ((R and R.Label and R.Label(wait / 60)) or format("a group in ~%s", mins(wait)))
      s.note = format("~%s clear, %s", mins(clear), grp)
      s.line = format("%s: ~%s with the wait, %s XP", tostring(s.name), mins(clear + wait), RP().FmtInt(s.xp))
      local it = { s = s, pos = s, w = clear + wait + K.DUNGEON_TALK, x = mob + qxp, pen = s.pen, kill = true, node = "dungeon" }
      local k, gain = P:Best(it)
      local hiI = P:HearthItem()
      local k2, g2
      if hiI then k2, g2 = P:Best(it, nil, hiI) end
      if g2 and (not gain or g2 > gain) then k, gain = k2, g2 else hiI = nil end
      if k and (not bestG or gain > bestG) then best, bestK, bestG, bestHi = it, k, gain, hiI end
      pause()
    end
  end
  if not best then return end
  local need = P.hc.lam * K.MARGIN_SEC
  if bestG < need then
    P.info.skip = P.info.skip or {}
    P.info.skip.dungeon = format("%s: %s short", tostring(best.s.name), mins((need - bestG) / P.hc.lam))
    return
  end
  tinsert(P.seq, bestK, best)
  best.s.gain = floor(bestG / P.hc.lam + 0.5)
  if bestHi then
    bestHi.s.line = format("Hearthstone to %s after it", tostring(bestHi.s.to or "your inn"))
    tinsert(P.seq, bestK + 1, bestHi)
    P.hearthUsed = true
  end
  P.info[#P.info + 1] = { kind = "dungeon", text = best.s.line, gain = best.s.gain, at = bestK }
end

-- 6. Town supplies (#103, #124)
function Nodes.Supply(P)
  local S, env = DR.Supply, P.env
  if not (S and S.KINDS and S.Plan and S.VendorNear) then return end
  local now = GetTime()
  local here = env.here
  for _, e in ipairs(S.KINDS) do
    local okP, st = pcall(S.Plan, S, e, now, here.map, here.x, here.y)
    if okP and type(st) == "table" and st.short and (st.buy or 0) > 0 then
      -- a stop of this plan with a vendor of it: the town errand does it there
      local folded
      for _, it in ipairs(P.seq) do
        local p = it.pos
        if p then
          local okV, n = pcall(S.VendorNear, S, st.items, p, K.FOLD_YD)
          if okV and n then folded = n break end
        end
      end
      if folded then
        P.info[#P.info + 1] = { kind = "supply", text = format("%s: at %s on the way", tostring(e.label or e.key), tostring(folded.name)), gain = 0 }
      else
        local n, nmap
        for _, ref in ipairs({ here, env.anchor or here }) do
          if not n then
            local okV, v = pcall(S.VendorNear, S, st.items, ref, K.BUY_REACH)
            if okV and v then n, nmap = v, ref.map end
          end
        end
        if n then
          local name = S.ItemName and S.ItemName(st.best) or tostring(e.label or "supplies")
          local s = { type = "BUY", node = "supply", item = st.best, count = (st.have or 0) + st.buy, npc = n.id,
            map = nmap, x = n.x, y = n.y, minutes = K.BUY_SEC / 60,
            cost = (tonumber(st.cost) or 0) > 0 and st.cost or nil } -- #146: the gold it holds back
          s.note = format("%d %s: the plan's fights need them", st.buy, tostring(name))
          s.line = format("Buy %d %s at %s", st.buy, tostring(name), tostring(n.name or "the vendor"))
          P:Try({ s = s, pos = s, w = K.BUY_SEC, x = 0, node = "supply" }, "the vendor", true)
        end
      end
    end
    pause()
  end
end

-- 6b. Bag space (#172): a mailbox stop when the bags would fill and a letter to the bank alt pays
-- The seconds full bags cost over a plan of T seconds with `free` slots: the loot past full (K.LOOT_COPPER a
-- level, at your time's value) and a vendor trip once they are full.
function Nodes.BagCost(free, T, level)
  local over = K.BAG_FILL * max(0, T) / 3600 - max(0, free)
  if over <= 0 then return 0, 0 end
  return over * K.LOOT_COPPER * max(1, level) / copperPerSec(level) + K.FULL_TRIP_SEC, over
end

-- The mailbox stop's price for state st (DR.Bank:Pressure: free, n, value) over T plan seconds: the seconds it
-- saves (room made, the value of holding what it mails instead of selling it) and its postage in seconds.
function Nodes.MailSaving(st, T, level)
  local before, over = Nodes.BagCost(st.free, T, level)
  if over <= 0 or (st.n or 0) <= 0 then return 0, 0, over end
  local after = Nodes.BagCost(st.free + st.n, T, level)
  local cps = copperPerSec(level)
  -- full bags would make you sell (or drop) that many of the items worth holding
  local forced = min(st.n, over) / st.n
  local hold = min(K.HOLD_CAP_SEC, forced * max(0, st.value or 0) / cps)
  local K2 = DR.Bank and DR.Bank.K
  local postage = (K2 and K2.POSTAGE or 30) * st.n / cps
  return before - after + hold, postage, over
end

-- #397: a sell or a hand-off, not the letter that makes room. It waits for a mailbox the route already passes.
local function sellOnly(P)
  local why = P.info.skip and P.info.skip.mail
  if type(why) ~= "string" then return false end
  return why:find("free bag slots", 1, true) or why:find("nothing in the bags", 1, true)
    or why:find("no bank alt", 1, true)
end

-- The mailbox the route already comes within MAIL_HUB_YD of (where you are, or a stop), the closest, and the
-- sequence index to stand it beside. The plan's hub is not a mailbox unless the route is already there (#397).
function Nodes.MailOnRoute(P)
  local L, env = DR.Live, P.env
  if not (L and L.NearestInn and env) then return nil end
  local best, bestD, bestK
  local function consider(ref, k)
    if not (type(ref) == "table" and ref.map and ref.x and ref.y) then return end
    local inn, d = L:NearestInn(ref.map, ref.x, ref.y)
    if type(inn) == "table" and d and d <= K.MAIL_HUB_YD and (not bestD or d < bestD) then
      best, bestD, bestK = inn, d, k
    end
  end
  consider(env.here, 1)
  for k, it in ipairs(P.seq or {}) do
    if type(it) == "table" then
      consider(it.pos, k)
      if it.tp and it.tp ~= it.pos then consider(it.tp, k) end
    end
    if k % 8 == 0 then pause() end
  end
  return best, bestK
end

function Nodes.MailInn(P)
  local inn = Nodes.MailOnRoute(P)
  return inn
end

function Nodes.Bags(P)
  local B, L, env = DR.Bank, DR.Live, P.env
  if not (B and B.Pressure and L and L.NearestInn) then return end
  local ok, st = pcall(B.Pressure, B)
  if not ok then DR:Error("nodes bags", st) return end
  if type(st) ~= "table" then return skip(P, "mail", "no bank alt (Settings > Bags and alts)") end
  if (st.n or 0) == 0 then return skip(P, "mail", "nothing in the bags for the bank alt") end
  local _, _, _, T = walk(P.seq, P.hc)
  local saving, postage, over = Nodes.MailSaving(st, T, env.level)
  if over <= 0 then return skip(P, "mail", format("%d free bag slots last this plan", st.free)) end
  local inn = Nodes.MailInn(P)
  if not inn then return skip(P, "mail", "no mailbox by where this plan plays") end
  -- its value: the room it makes and the worth of holding the items, less the postage (copper at your time's
  -- value), in whole seconds
  local v = -floor(postage - saving + 0.5)
  local s = { type = "MAIL", node = "mail", npc = inn.npc, map = inn.map, x = inn.x, y = inn.y, to = st.to, count = st.n,
    minutes = K.MAIL_SEC / 60, v = v, vp = { bags = floor(saving + 0.5), copper = -floor(postage + 0.5) } }
    -- the slots the letter carries (Nodes.Market leaves them to it: one owner per item)
  s.carry = {}
  for _, c in ipairs(type(st.items) == "table" and st.items or {}) do
    if c.bag and c.slot then s.carry[c.bag .. ":" .. c.slot] = true end
  end
  -- #174: the letter names its items; the shorter forms are for a narrow row
  local ph = type(st.items) == "table" and #st.items > 0 and B.MailPhrase and B.MailPhrase(st.items, tostring(st.to))
  if ph then
    s.line = format("%s at the mailbox by %s", ph[1], tostring(inn.name or "the inn"))
    s.short = { ph[1], ph[2], ph[3] }
  else
    s.line = format("Mail %d item%s to %s at the mailbox by %s", st.n, st.n == 1 and "" or "s", tostring(st.to),
      tostring(inn.name or "the inn"))
  end
  s.note = format("the bags fill in this plan (%d free, ~%d more loot); the letter frees %d slot%s", st.free,
    floor(K.BAG_FILL * T / 3600 + 0.5), st.n, st.n == 1 and "" or "s")
  P:Try({ s = s, pos = s, w = K.MAIL_SEC, x = 0, v = v, vp = s.vp, node = "mail" }, "the mailbox", false)
end

-- 6c. The auction house (#115): DR.Market's sale list sold in person at a capital the plan passes, else by the alt that
-- posts, else a trip; priced as the extra over vendoring. One owner per item: buys and waiting mail ride along.
-- the buys' hover rows: the verdict and the numbers (M5: the owner decides on them)
local function buyHover(s, buys)
  if #buys == 0 then return end
  s.hover = s.hover or { { title = "Why: " .. tostring(s.line) } }
  for _, b in ipairs(buys) do
    s.hover[#s.hover + 1] = { "Buy", format("%s (%s): %s", tostring(b.name), DR.Market.Money(b.price), tostring(b.why)) }
    s.hover[#s.hover + 1] = { "Numbers", tostring(b.numbers) }
  end
end
-- #778: the tag names what the buys are: weapons are not set pieces
local function buyTag(buys)
  local w = 0
  for _, b in ipairs(buys) do if b.weapon then w = w + 1 end end
  local what = w == #buys and "weapon upgrade" or w == 0 and "set piece" or "piece"
  return format("%d %s%s you can afford", #buys, what, #buys == 1 and "" or "s")
end
local function buyRows(buys)
  local out = {}
  for _, b in ipairs(buys) do
    out[#out + 1] = { id = b.id, name = b.name, price = b.price, gainSec = b.gainSec, net = b.net, want = b.want, n = b.n,
      q = b.q }
  end
  return out
end

-- the AH stop: mode "city" (on the way) or "trip"; buys (#248, M.BuyPlan): their gold on its clock (s.cost)
local function marketItem(M, au, items, V, cps, mode, city, buys, bTotal, bValue)
  local n = #items
  buys = buys or {}
  local w = M.K.AH_STOP_SEC + M.K.POST_SEC * n + M.BK.BUY_SEC * #buys
  local vsec = floor(V / cps + 0.5)
  local v = vsec + (bValue or 0)
  local s = { type = "AH", node = "market", npc = au.npc, name = au.name, map = au.map, x = au.x, y = au.y, city = city,
    mode = mode, count = n, value = V, sells = {}, ids = M.Keeps(items), minutes = floor(w / 6 + 0.5) / 10, v = v }
  for _, e in ipairs(items) do s.sells[#s.sells + 1] = { bag = e.bag, slot = e.slot, id = e.id, n = e.n, net = e.net } end
  s.vp = { market = vsec, buy = #buys > 0 and bValue or nil }
  local parts = {}
  if n > 0 then parts[#parts + 1] = format("sell %s (~%s)", M.Names(items), M.Money(V)) end
  if #buys > 0 then
    s.buys, s.cost, s.got = buyRows(buys), bTotal, {}
    for _, b in ipairs(buys) do s.got[#s.got + 1] = { id = b.id, want = b.want } end
    parts[#parts + 1] = "buy " .. M.BuyNames(buys)
  end
  local what = table.concat(parts, ", ")
  if mode == "city" then s.line = format("%s AH: %s: you pass the city anyway", tostring(city), what)
  elseif n > 0 then s.line = format("%s AH: %s: worth the trip, no alt to post them", tostring(city), what)
  else s.line = format("%s AH: %s: worth the trip", tostring(city), what) end
  s.note = n > 0 and format("%d item%s the auction house pays ~%s more for than a vendor", n, n == 1 and "" or "s", M.Money(V))
    or buyTag(buys)
  buyHover(s, buys)
  return { s = s, pos = s, w = w, x = 0, v = v, vp = s.vp, node = "market" }
end

-- the alt's mailbox stop: the letter, the switch to the alt and its posting (AltMail.SwitchSec), the postage; #248:
-- and the pieces it buys for you with its gold (asked as the stop is done: Market.Ask)
local function altItem(M, inn, items, V, cps, alt, buys, bValue)
  local n = #items
  buys = buys or {}
  local sw = DR.AltMail.SwitchSec()
  local postage = ((DR.Bank and DR.Bank.K and DR.Bank.K.POSTAGE) or 30) * n -- copper
  local vsec = (n > 0 and floor((V - postage) / cps + 0.5) or 0) + (bValue or 0)
  local w = K.MAIL_SEC + sw
  local s = { type = "MAIL", node = "mail", npc = inn.npc, map = inn.map, x = inn.x, y = inn.y, to = alt.to, count = n,
    minutes = floor(w / 6 + 0.5) / 10, v = vsec, alt = { to = alt.to, ids = M.Keeps(items) }, carry = {} }
  for _, e in ipairs(items) do s.carry[e.bag .. ":" .. e.slot] = true end
  s.vp = { market = vsec }
  local who = tostring(alt.name or alt.to)
  local buyText = #buys > 0 and format("buys %s for you", M.BuyNames(buys)) or nil
  if #buys > 0 then s.alt.buys = buyRows(buys) end
  if n > 0 then
    s.line = format("Mail %s to %s at the mailbox by %s; %s posts them (~%s)%s", M.Names(items), tostring(alt.to),
      tostring(inn.name or "the inn"), who, M.Money(V), buyText and (" and " .. buyText) or "")
  else
    s.line = format("Log in %s at the mailbox by %s: it %s and mails it back", who, tostring(inn.name or "the inn"),
      tostring(buyText))
  end
  s.note = format("the switch to %s (~%s) and the postage cost less than a trip to a capital", who, mins(sw))
  buyHover(s, buys)
  return { s = s, pos = s, w = w, x = 0, v = vsec, vp = s.vp, node = "mail" }
end

-- the capital's auctioneer of your side fewest seconds from here (a trip): auctioneer, city name
local function tripAuctioneer(M, side, here)
  local best, bestSec, bestCity
  for map, sd in pairs(M.CAP_SIDE) do
    if sd == side then
      local au = M.Auctioneer(map, here)
      local sec = au and here and travel(here, au)
      if sec and (not bestSec or sec < bestSec) then best, bestSec, bestCity = au, sec, DR.Live.CITY[map] end
    end
  end
  return best, bestCity
end

local function market(P)
  local M, env = DR.Market, P.env
  if not (M and M.SalesCached) then return end
  local ah = DR.Pref and DR.Pref("ah") -- #779: none | buy (no sales) | both
  if ah == "none" then return skip(P, "market", "no auction house (your setting)") end
  local list = M.SalesCached() -- (read only: the job runs outside the plan)
  if ah == "buy" then list = {} end
  local cands = M.BuysCached and M.BuysCached() or nil -- #248 (read only, the same way)
  local hasCands = type(cands) == "table" and #cands > 0
  local staged, sValue = {}, 0 -- #483: the plan's quest items the helper buys and mails ahead
  if M.StagedIn then staged, sValue = M.StagedIn(P.seq) end
  if not list and not hasCands and #staged == 0 then return skip(P, "market", "the bags are not read yet") end
  local carried, mailIt, held = {}, nil, 0
  for _, it in ipairs(P.seq) do
    local s = it.s
    if type(s) == "table" and s.type == "MAIL" then
      mailIt = mailIt or it
      for k in pairs(type(s.carry) == "table" and s.carry or {}) do carried[k] = true end
    end
    -- the plan's other buys (supplies, trainers, the weapon) come first (Nodes.Weapon's rule)
    local c = type(s) == "table" and s.node and s.node ~= "market" and tonumber(s.cost) or nil
    if c and c > 0 then held = held + c end
  end
  local items, V = {}, 0
  for _, e in ipairs(list or {}) do
    if not carried[e.bag .. ":" .. e.slot] then items[#items + 1] = e; V = V + (e.gain or 0) end
  end
  if V <= 0 then items, V = {}, 0 end
  if #items == 0 and not hasCands and #staged == 0 then
    return skip(P, "market", "nothing in the bags the auction house pays more for")
  end
  local level = env.level
  -- #248 (Q1: gold in hand only, never what the sales will bring): in person your money less the plan's holds
  local cash = DR.Num and DR.Num(GetMoney) or 0
  local buys, bTotal, bValue = {}, 0, 0
  -- #779: the epic mount at 60 holds its gold first
  local goal = DR.Plan.GoalReserve and DR.Plan.GoalReserve(level, cash - held) or 0
  if hasCands then buys, bTotal, bValue = M.BuyPlan(cands, cash - held - goal, level) end
  -- the alt's letter carries only what goes to that alt anyway (M.ForAlt: its route or the bank alt's, never back to
  -- where it came from); the city and a trip sell the whole list. #248: the alt buys with its own gold.
  local alt, anyAlt = M.PostAlt(items)
  local aItems, aV = M.ForAlt(items, alt)
  if #aItems == 0 or aV <= 0 then alt = nil end
  local aBuys, aValue = {}, 0
  if hasCands or #staged > 0 then
    local ba = alt or (M.BuyAlt and M.BuyAlt())
    if ba then
      local _
      if hasCands then
        aBuys, _, aValue = M.BuyPlan(cands, tonumber(ba.money) or 0, level)
        aBuys, aValue = M.NotAsked(aBuys, aValue) -- #1421: asked once
      end
      for _, r in ipairs(staged) do aBuys[#aBuys + 1] = r end
      if #staged > 0 then aValue = aValue + sValue end
      if #aBuys > 0 and not alt then alt, anyAlt = ba, true; aItems, aV = M.ForAlt(items, ba) end
    end
  end
  if alt and (#aItems == 0 or aV <= 0) then aItems, aV = {}, 0 end
  if #items == 0 and #buys == 0 and #aBuys == 0 then
    return skip(P, "market", "nothing in the bags the auction house pays more for, no set piece you can afford")
  end
  local cps, lam = copperPerSec(level), P.hc.lam
  local need = lam * K.MARGIN_SEC
  local side = Nodes._.side()
  local _, TT = walk(P.seq, P.hc)
  local city = M.CityIn(P.seq, TT, side)
  local itC, gC
  local inPerson = #items > 0 or #buys > 0
  if city and inPerson then
    local au = M.Auctioneer(city.map, city.pos)
    if au then
      itC = marketItem(M, au, items, V, cps, "city", city.name, buys, bTotal, bValue)
      local _
      _, gC = P:Best(itC)
    end
  end
  local itA, gA, fold
  if alt and mailIt then
    -- a mailbox stop of this plan to the same alt: the switch, the posting and the buys folded into it
    if M.SameChar(mailIt.s.to, alt.to) then
      local R = Nodes._.RP()
      local sw = DR.AltMail.SwitchSec()
      local postage = ((DR.Bank and DR.Bank.K and DR.Bank.K.POSTAGE) or 30) * #aItems
      local vsec = (#aItems > 0 and floor((aV - postage) / cps + 0.5) or 0) + aValue
      local base = R:Score(P.seq, P.hc)
      mailIt.w, mailIt.v = (mailIt.w or 0) + sw, (mailIt.v or 0) + vsec
      gA = R:Score(P.seq, P.hc) - base
      mailIt.w, mailIt.v = mailIt.w - sw, mailIt.v - vsec
      fold = { sw = sw, vsec = vsec }
    else
      P.info.skip = P.info.skip or {}
      P.info.skip.marketAlt = format("the mailbox stop mails %s, the posting alt is %s: one switch can't do both",
        tostring(mailIt.s.to), tostring(alt.to))
    end
  elseif alt then
    -- #397: the alt's mailbox is one the route already passes, never the plan's hub. With room in the bags the
    -- letter stands beside that stop and does not pull a leg or a hearth back.
    local inn, at = Nodes.MailOnRoute(P)
    if inn then
      itA = altItem(DR.Market, inn, aItems, aV, cps, alt, aBuys, aValue)
      if sellOnly(P) then itA.placeAt, itA.noHearth = at, true end
      local _
      _, gA = P:Best(itA)
    end
  end
  local mode = M.Pick(gC, gA, need, lam, anyAlt)
  if mode == "city" then
    P:Try(itC, "the auction house")
  elseif mode == "alt" and fold then
    -- (the Bags bundle was priced before this fold: its value is recorded in the info row below)
    local s = mailIt.s
    mailIt.w, mailIt.v = (mailIt.w or 0) + fold.sw, (mailIt.v or 0) + fold.vsec
    s.v, s.minutes = mailIt.v, floor(mailIt.w / 6 + 0.5) / 10
    s.vp = s.vp or {}
    s.vp.market = fold.vsec
    mailIt.vp = s.vp
    s.count = (s.count or 0) + #aItems
    s.alt = { to = alt.to, ids = M.Keeps(aItems), fold = true, buys = #aBuys > 0 and buyRows(aBuys) or nil }
    s.carry = s.carry or {}
    for _, e in ipairs(aItems) do s.carry[e.bag .. ":" .. e.slot] = true end
    local who = tostring(alt.name or alt.to)
    local post = #aItems > 0 and format("post %s (~%s)", M.Names(aItems), M.Money(aV)) or nil
    local buy = #aBuys > 0 and format("buy %s for you", M.BuyNames(aBuys)) or nil
    s.line = format("%s; then log in %s to %s", Nodes.Line(s), who, post and buy and (post .. " and " .. buy) or post or buy)
    buyHover(s, aBuys)
    P.info[#P.info + 1] = { kind = "market", text = s.line, gain = floor(gA / lam + 0.5) }
  elseif mode == "alt" then
    P:Try(itA, "the mailbox for the alt")
  elseif mode == "trip" and inPerson then
    local au, cname = tripAuctioneer(M, side, env.here)
    if not au then return skip(P, "market", "no auctioneer known (the services index)") end
    P:Try(marketItem(M, au, items, V, cps, "trip", cname, buys, bTotal, bValue), "the auction house")
  else
    if alt and not itA then
      return skip(P, "market", sellOnly(P) and "the letter waits for a mailbox on the way" or "no mailbox on the way")
    end
    local parts = {}
    if #items > 0 then parts[#parts + 1] = format("selling %s (~%s)", M.Names(items), M.Money(V)) end
    if #buys > 0 or #aBuys > 0 then parts[#parts + 1] = "buying " .. M.BuyNames(#buys > 0 and buys or aBuys) end
    skip(P, "market", format("%s does not pay the stop", table.concat(parts, " and ")))
  end
end

-- #247: the mail that waits (Market.Waiting): folded into a mailbox stop of this plan, else its AH stop (a mailbox
-- stands by every auction house); a purchase an alt mailed (#248) with no such stop gets a mailbox stop of its own.
local function pickup(P)
  local M = DR.Market
  local w = M and M.Waiting and M.Waiting()
  if not w then return end
  local text = M.WaitingText(w)
  local stop
  for pass = 1, 2 do
    for _, it in ipairs(P.seq) do
      local s = it.s
      if type(s) == "table" and s.node and s.type == (pass == 1 and "MAIL" or "AH") then stop = it break end
    end
    if stop then break end
  end
  if stop then
    local s = stop.s
    if not s.mailAlso then
      s.mailAlso = text
      s.also = s.also or {}
      s.also[#s.also + 1] = "take your mail: " .. tostring(text)
      s.line = Nodes.Line(s) .. "; also take your mail"
      s.note = (s.note and (s.note .. "; ") or "") .. format("also take your mail (%s)", tostring(text))
      P.info[#P.info + 1] = { kind = "pickup", text = "also take your mail: " .. tostring(text), gain = 0 }
    end
    return
  end
  if #w.buys == 0 then return skip(P, "pickup", format("your mail waits (%s): no mailbox stop in this plan", tostring(text))) end
  local inn = Nodes.MailInn(P)
  if not inn then return skip(P, "pickup", "no mailbox by where this plan plays") end
  local v, ids, names, from = 0, {}, {}, nil
  for _, e in ipairs(w.buys) do
    v = v + (tonumber(e.gain) or 0)
    ids[#ids + 1] = { id = e.id, want = (tonumber(e.have0) or 0) + 1 }
    names[#names + 1] = { id = e.id, name = e.name or ("item " .. tostring(e.id)), n = 1 }
    from = from or (tostring(e.to):gsub("%-.*$", ""))
  end
  local what = M.Names(names)
  v = floor(v + 0.5)
  local s = { type = "MAIL", node = "mail", npc = inn.npc, map = inn.map, x = inn.x, y = inn.y, to = from, count = #ids,
    take = { from = from, ids = ids, what = what }, minutes = K.MAIL_SEC / 60, v = v, vp = { pickup = v } }
  s.line = format("Take %s from %s at the mailbox by %s", what, tostring(from), tostring(inn.name or "the inn"))
  s.note = format("%s bought it for you and mailed it", tostring(from))
  P:Try({ s = s, pos = s, w = K.MAIL_SEC, x = 0, v = v, vp = s.vp, node = "mail" }, "the mailbox for your purchase")
end
Nodes.MarketPickup = pickup

-- #123: timed as "nodes: market" in /dr perf (debug mode); a run the plan paused in is not counted (its frames apart)
function Nodes.Market(P)
  local Pf = DR.Perf
  if not (Pf and Pf.On and Pf.On() and Pf.Add and Pf.Clock) then market(P); return pickup(P) end
  local R = RP()
  local st = R and R.live and R.live.stats
  local y0, t0 = st and st.yields, Pf.Clock()
  market(P)
  pickup(P)
  local t1 = Pf.Clock()
  if t0 and t1 and (st and st.yields) == y0 then Pf.Add("nodes: market", t1 - t0) end
end

-- 7. Grind block
-- The nearest spawn of NPC id on pt's map: {map, x, y}, yards.
local spawnTmp = {}
local function nearSpawn(id, pt)
  local h = help()
  local spawns = h and h.qget("NpcDB", id, "spawns")
  if type(spawns) ~= "table" then return nil end
  local bx, by, bd
  local tmp = spawnTmp
  tmp.map = pt.map
  for area, pts in pairs(spawns) do
    if h.areaUi(area) == pt.map and type(pts) == "table" then
      for _, p in ipairs(pts) do
        local x, y = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
        if x and y and x >= 0 and y >= 0 then
          tmp.x, tmp.y = x, y
          local d = PD(pt, tmp)
          if d and (not bd or d < bd) then bx, by, bd = x, y, d end
        end
      end
    end
  end
  if not bd then return nil end
  return { map = pt.map, x = bx, y = by }, bd
end

function Nodes.Grind(P)
  local R = RP()
  local GUARD, COST = R.LIVE_GUARD, R.COST
  if not (GUARD and GUARD.Index) then return end
  local P0, _, LV, T, left = walk(P.seq, P.hc)
  local n = #P.seq + 1
  local lv0 = P.env.level
  if LV[n] > lv0 or lv0 >= 60 then return skip(P, "grind", "the quests reach the level") end
  if K.grindHeld and R.V6 and R.V6.StayHasWork and R.V6.StayHasWork(K.grindHeldFold) then
    return skip(P, "grind", "the stay still has work")
  end
  local at = P0[n] or P.env.anchor or P.env.here
  if not at then return end
  local idx = GUARD.Index()
  local party = (DR.Situation().size) or 1
  local best
  for _, g in ipairs(idx[at.map] or {}) do
    local ml = (g.lo + g.hi) / 2
    if not g.elite and g.hi >= lv0 - K.GRIND_LO and g.lo <= lv0 + K.GRIND_HI then
      local p, d = nearSpawn(g.id, at)
      if p and d <= K.GRIND_YD then
        -- (new #97: Model.Grind, the one model's grind price: the kill loop with its walk between mobs, and your pull)
        local sec, pd, xp = (COST.Grind or COST.Kill)(lv0, ml, false, party)
        if xp > 0 then
          local kills = min(ceil(left / xp), floor(K.GRIND_MAX / max(1, sec)))
          local w = kills * sec + COST.RiskSec(pd * kills, p, lv0)
          local rate = kills * xp / max(1, w + travel(at, p))
          if kills > 0 and (not best or rate > best.rate) then
            best = { g = g, p = p, kills = kills, sec = sec, xp = xp, w = w, rate = rate, risk = pd * kills, full = kills * xp >= left }
          end
        end
      end
      pause()
    end
  end
  local lam, ask = P.lamP, P.ask
  -- #290 (Plan.K.hurdleBid, a plan): the camp's seconds an XP at most the plan's ask; else the level's usual rate
  local low = best and (ask and best.rate * ask < K.GRIND_MIN or not ask and best.rate < lam * K.GRIND_MIN)
  if not best or low then
    P.info.skip = P.info.skip or {}
    P.info.skip.grind = not best and "no camp near the plan's end"
      or ask and format("%s costs %.2f s an XP, over the plan's %.2f", tostring(best.g.name), 1 / best.rate, ask)
      or format("%s pays %d XP/h, under the level's %d", tostring(best.g.name), floor(best.rate * 3600), floor(lam * 3600))
    return
  end
  local b = best
  local s = { type = "GRIND", node = "grind", name = tostring(b.g.name), mobs = { b.g.id }, map = b.p.map, x = b.p.x, y = b.p.y,
    radius = 80, minutes = floor(b.w / 6 + 0.5) / 10, xp = floor(b.kills * b.xp + 0.5),
    untilLevel = b.full and (lv0 + 1) or nil, risk = b.risk >= 0.005 and floor(b.risk * 1000 + 0.5) / 1000 or nil }
  s.note = format("%d %s (level %d-%d): no quest here pays more", b.kills, tostring(b.g.name), b.g.lo, b.g.hi)
  s.line = format("Grind %s%s: ~%s", tostring(b.g.name), b.full and format(" to level %d", lv0 + 1) or "", mins(b.w))
  tinsert(P.seq, n, { s = s, pos = s, w = b.w, x = b.kills * b.xp, kill = true, node = "grind" })
  s.gain = ask and floor((b.rate * ask - 1) * b.w + 0.5) or floor((b.rate - lam) * b.w / max(1e-6, lam) + 0.5)
  P.info[#P.info + 1] = { kind = "grind", text = s.line, gain = s.gain, at = n }
end

-- 8. Death as travel (#123)
function Nodes.Deathwarp(P)
  if DR.Moves and DR.Moves.Hardcore and DR.Moves.Hardcore() then return end -- never advise dying on a Hardcore realm (#253)
  local Death = DR.Death
  if not (Death and Death.NearestGraveyard and Death.Price) then return end
  local Ps, _, LV = walk(P.seq, P.hc)
  local best
  for k = 1, #P.seq do
    local it = P.seq[k]
    local A, B = Ps[k], it.pos
    if A and B and not it.run then
      local leg = travel(A, B)
      if leg >= K.WARP_LEG then
        local G = Death:NearestGraveyard(A)
        if G then
          local pr = Death.Price({ healer = G, next = B, level = LV[k] })
          local h = pr and pr.healer
          if h then
            local cost = K.DIE_SEC + h.sec
            local pen = K.WARP_PEN + (DR.Pref("deathwarp") == false and K.WARP_OFF or 0)
            local save = leg - cost - pen
            if save >= max(K.WARP_MIN, K.WARP_FRAC * leg) and (not best or save > best.save) then
              best = { k = k, G = G, h = h, leg = leg, cost = cost, save = save, pen = pen }
            end
          end
        end
      end
    end
    if k % 6 == 0 then pause() end
  end
  if not best then return skip(P, "deathwarp", "no learned graveyard makes a long leg clearly quicker") end
  local b = best
  local w = b.cost - (b.h.after or 0) -- the run from the graveyard is Replan:Score's travel
  local where = mapName(b.G.map) or "the graveyard"
  local s = { type = "DEATHWARP", node = "deathwarp", to = where, tp = { map = b.G.map, x = b.G.x, y = b.G.y },
    minutes = floor(w / 6 + 0.5) / 10, pen = b.pen, deathwarp = true }
  local bits = {}
  if (b.h.sick or 0) > 0 then bits[#bits + 1] = "resurrection sickness " .. mins(b.h.sick) end
  if (b.h.copper or 0) > 0 and Death.Money then bits[#bits + 1] = "repair " .. tostring(Death.Money(b.h.copper)) end
  s.note = format("Die here on purpose and take the spirit healer (%s): ~%s quicker than the walk%s", where, mins(b.save),
    #bits > 0 and (" (" .. table.concat(bits, ", ") .. ")") or "")
  s.line = format("Deathwarp to %s: ~%s quicker than the walk", where, mins(b.save))
  tinsert(P.seq, b.k, { s = s, tp = s.tp, w = w, x = 0, pen = b.pen, node = "deathwarp" })
  s.gain = floor(b.save + 0.5)
  P.info[#P.info + 1] = { kind = "deathwarp", text = s.line, gain = s.gain, at = b.k }
end

-- The entry point
-- (a dungeon or grind first: a trainer at the next level has a place once the plan reaches it)
-- (new #115: the auction house after the trainers and the weapon master: a capital they bring is on the way)
Nodes.ORDER = { "Dungeon", "Supply", "Bags", "Grind", "Train", "Weapon", "Market", "Hearth", "Bind", "Deathwarp", "Fold" }

-- The hurdle (XP/s) and, with Plan.K.hurdleBid (#290), the price of XP in seconds: bid, ask, from. With a plan, the
-- hurdle is 1 / bid (Plan.XPSec), as the stage search's; with none, or the switch off, the larger of the level's usual
-- rate and the line's own (bid, ask nil).
function Nodes.Hurdle(level, lamP, X0, T0)
  local Pl = DR.Plan
  if Pl and Pl.K and Pl.K.hurdleBid and Pl.XPSec then
    local bid, ask, from = Pl.XPSec(level)
    if from ~= "grind" and bid and bid > 0 then return 1 / bid, bid, ask, from end
  end
  return DR.Value.Hurdle(lamP, X0, T0)
end

-- seq: scorer items; ctx: Replan:Score's context; env = {here, level, anchor, alt, head, order} (order: Moves.NodeOrder's).
-- Returns the sequence with the nodes in, and info: what was added or left out and why ({kind, text, gain}, skip;
-- hurdle XP/h; with hurdleBid, price = {bid, from}: seconds an XP for /dr why).
function Nodes:Place(seq, ctx, env)
  local R = RP()
  local info = {}
  if not (R and R.LiveHelp and R.Score) then return seq, info end
  local lamP = R.LiveHelp.levelLam(env.level)
  local _, T0, _, _, X0 = R:Score(seq, ctx)
  local hurdle, bid, ask = Nodes.Hurdle(env.level, lamP, X0, T0)
  local P = setmetatable({ seq = seq, env = env, info = info, lamP = lamP, ask = ask,
    hc = { from = ctx.from, level = ctx.level, xpLeft = ctx.xpLeft, lam = hurdle, tc = ctx.tc, turninIn = ctx.turninIn },
    hearth = Nodes.HearthState(), order = env.order }, Place)
  -- Each ORDER builder is a sub-router's Propose (DR.Routers): its bundle places itself
  -- with Place:Try, in this order (an alt plan has no Supply, Bags or Fold)
  DR.Routers:Arbitrate(P)
  info.hurdle = floor(hurdle * 3600 + 0.5)
  if DR.Plan and DR.Plan.K and DR.Plan.K.hurdleBid then
    info.price = { bid = bid or 1 / hurdle, from = bid and "plan" or "line" }
  end
  return P.seq, info
end

-- One plain line for a node step (the Route tooltip, the plan's hover): no step numbers.
function Nodes.Line(s)
  if type(s) ~= "table" then return "" end
  if s.line then return tostring(s.line) end
  local t = s.type
  if t == "HEARTH" then return "Hearthstone to " .. tostring(s.to or "your inn") end
  if t == "BIND" then return "Bind at the inn" end
  if t == "TRAIN" then return "Train at " .. tostring(s.name or "the trainer") end
  if t == "GRIND" then return "Grind " .. tostring(s.name or "here") end
  if t == "DUNGEON" then return tostring(s.name or "Dungeon") end
  if t == "DEATHWARP" then return "Deathwarp to " .. tostring(s.to or "the graveyard") end
  if t == "MAIL" then return "Mail to " .. tostring(s.to or "your bank alt") end
  if t == "AH" then return "Auction house in " .. tostring(s.city or "the capital") end -- new #115
  return tostring(s.note or s.name or t)
end
