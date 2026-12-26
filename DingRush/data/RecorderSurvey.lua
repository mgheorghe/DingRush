-- Recorder, part 5/5: the survey records that check the world copy against the game, each behind its own setting
-- (DingRushDB.settings.survey.<item>). Event-driven only; a world fact leaves only when the player copies a share string.
-- Items and what they write: docs/RECORDS.md "Survey items".
local _, DR = ...
local Recorder = DR.Recorder
local Rec, Pos, npcID = Recorder._.Rec, Recorder._.Pos, Recorder._.npcID
local format, floor, tonumber, tostring, type, pairs, ipairs = string.format, math.floor, tonumber, tostring, type,
  pairs, ipairs
local sub, concat, sort, GetTime = string.sub, table.concat, table.sort, GetTime

local Survey = {}
DR.Survey = Survey
-- #268: the one default of every survey item; a public package sets it false (#1); this tree keeps it on
Survey.DEFAULT = true
--[===[@non-alpha@
Survey.DEFAULT = false
--@end-non-alpha@]===]
Survey.ITEMS = {
  { key = "build", label = "Client build in every session" },
  { key = "npc", label = "The NPC at every quest dialog" },
  { key = "offers", label = "The quests an NPC offers, taken or not" },
  { key = "objectives", label = "Objective areas of quests in the log" },
  { key = "loot", label = "Corpse and node identity, and where you loot" },
  { key = "taxi", label = "The flight network and fares at each flight master" },
  { key = "xpbuff", label = "The XP buffs up at a hand-in" },
  { key = "respawn", label = "Respawns of the mobs you killed" },
  { key = "shops", label = "Vendor stock and trainer lists" },
  { key = "indoors", label = "Going in and out of buildings and caves" },
  { key = "dense", label = "A position every 2 s indoors and in the capitals", off = true },
}
local OFF = {} -- items that start off (#304: the extra records cost SavedVariables space)
for _, it in ipairs(Survey.ITEMS) do if it.off then OFF[it.key] = true end end
Survey.DIALOG_S = 120   -- s a quest dialog's NPC stays the one of its accept or hand-in
Survey.MOVED = 0.5      -- map % an objective point must move to be written again
Survey.TAXI_EVERY = 86400
Survey.MAX_NPCS, Survey.MAX_TAXI = 400, 80
Survey.DENSE_S = 1.5    -- s between positions indoors and in a capital (the 1 s ticker makes it 2)
Survey.CAPITALS = { [1453] = true, [1454] = true, [1455] = true, [1456] = true, [1457] = true, [1458] = true }

function Survey.On(item)
  local s = type(DingRushDB) == "table" and type(DingRushDB.settings) == "table" and DingRushDB.settings.survey
  local v
  if type(s) == "table" then v = s[item] end
  if v == nil then return Survey.DEFAULT and not OFF[item] end
  return v and true or false
end
function Survey.Set(item, v)
  if type(DingRushDB) ~= "table" then return end
  DingRushDB.settings = DingRushDB.settings or {}
  local s = DingRushDB.settings.survey
  if type(s) ~= "table" then s = {}; DingRushDB.settings.survey = s end
  s[item] = v and true or false
end
DR.SurveyOn = Survey.On
local on = Survey.On

-- DingRushLog.survey.<part>: the per-character memory of what was already written
local function mem(part)
  local L = DingRushLog
  if type(L) ~= "table" then return nil end
  if type(L.survey) ~= "table" then L.survey = {} end
  if type(L.survey[part]) ~= "table" then L.survey[part] = {} end
  return L.survey[part]
end
-- a new key in a memory part; over max + 40 it keeps the newest max (DR.CapKeyed walks the table, so not every time)
local counts = setmetatable({}, { __mode = "k" }) -- memory table -> its entries
function Survey.Remember(seen, key, v, max)
  local new = seen[key] == nil
  seen[key] = v
  if new then
    local n = counts[seen]
    if n then n = n + 1 else n = 0; for _ in pairs(seen) do n = n + 1 end end
    if n > max + 40 then n = n - DR.CapKeyed(seen, max, "t") end
    counts[seen] = n
  end
end
local remember = Survey.Remember
-- a short checksum of a string (a list's identity: the same list, the same number)
local function sum(str)
  local h = #str
  for i = 1, #str do h = (h * 31 + str:byte(i)) % 2147483647 end
  return h
end
local function num2(v)
  v = tonumber(v)
  if not v then return "" end
  v = floor(v * 100 + 0.5) / 100
  return v == floor(v) and format("%d", v) or tostring(v)
end

-- build ----------------------------------------------------------------
-- The loaded addons as "folder:version;..." (#501): folder names and versions only, never a Title or a note.
local function addonApi(name) -- C_AddOns.X, else the old global X
  local C = _G.C_AddOns
  local f = type(C) == "table" and C[name] or _G[name]
  return type(f) == "function" and f or nil
end

local function clean(x) return (tostring(x or ""):gsub("[;:,%c]", "")) end

function Survey.AddonList()
  local num, info, loaded, meta = addonApi("GetNumAddOns"), addonApi("GetAddOnInfo"), addonApi("IsAddOnLoaded"),
    addonApi("GetAddOnMetadata")
  if not (num and info and loaded) then return nil end
  local out = {}
  for i = 1, num() or 0 do
    local name = info(i)
    if type(name) == "string" and loaded(name) then
      out[#out + 1] = clean(name) .. ":" .. clean(meta and meta(name, "Version"))
    end
  end
  return #out > 0 and table.concat(out, ";") or nil
end

function Survey.SessionStart(s)
  if Survey.ResetRespawns then Survey.ResetRespawns() end
  if type(s) == "table" and on("build") then s.addons = Survey.AddonList() end
  if type(s) ~= "table" or not on("build") or type(GetBuildInfo) ~= "function" then return end
  local ok, version, build, _, toc = pcall(GetBuildInfo)
  if not ok then return end
  s.client, s.tocv = DR.Plain(version), DR.Plain(toc)
  if s.build == nil then s.build = DR.Plain(build) end
end

-- spawn numbers (loot) ---------------------------------------------------
-- The GUID's last part (hex, 10 digits) as a decimal string: exact in a double, never read as a number with an
-- exponent by the tools. nil for a player, a pet or an item.
local SPAWN_KIND = { Creature = true, GameObject = true, Vehicle = true }
function Survey.SpawnOf(guid)
  guid = DR.Plain(guid)
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, _, sp = strsplit("-", guid)
  if not SPAWN_KIND[kind] or type(sp) ~= "string" or sp == "" or #sp > 13 then return nil end
  local n = 0
  for i = 1, #sp do
    local d = tonumber(sub(sp, i, i), 16)
    if not d then return nil end
    n = n * 16 + d
  end
  return format("%.0f", n)
end
function DR.SurveySpawn(unit)
  if not on("loot") or not UnitGUID then return nil end
  return Survey.SpawnOf(UnitGUID(unit))
end

-- npc: the quest dialog's NPC ----------------------------------------------
local dialog = { a = nil, t = nil } -- kind -> {q, npc, at}
local function noteDialog(kind)
  if not on("npc") then return end
  local q = DR.U.num(GetQuestID and GetQuestID())
  local id = npcID("npc") or npcID("questnpc")
  if q and q ~= 0 and id then dialog[kind] = { q = q, npc = id, at = GetTime() } end
end
DR:On("QUEST_DETAIL", function() noteDialog("a") end)
DR:On("QUEST_PROGRESS", function() noteDialog("t") end)
DR:On("QUEST_COMPLETE", function() noteDialog("t") end)
-- "a" (accept) or "t" (hand-in): the NPC whose dialog showed quest q a moment ago, else nil
function DR.SurveyDialogNpc(kind, q)
  local d = dialog[kind]
  if not (d and d.q == q and on("npc")) then return nil end
  if GetTime() - d.at > Survey.DIALOG_S then return nil end
  return d.npc
end

-- offers: the quests an NPC offers ------------------------------------------
local function flags(trivial, freq, repeatable)
  local f = ""
  if trivial then f = f .. "t" end
  if repeatable then f = f .. "r" end
  if freq == 1 then f = f .. "d" elseif freq == 2 then f = f .. "w" end
  return f
end
local function writeOffers(avail, active)
  if #avail == 0 and #active == 0 then return end
  local id = npcID("npc")
  if not id then return end
  local lv = DR.U.level()
  local seen = mem("qg")
  local key = tostring(id)
  local e = seen and seen[key]
  local a, b = concat(avail, ";"), concat(active, ";")
  local sig = sum(a .. "|" .. b)
  if e and e.lv == lv and e.sig == sig then return end
  if seen then remember(seen, key, { lv = lv, sig = sig, t = time() }, Survey.MAX_NPCS) end
  local map, x, y = Pos()
  Rec("qg", id, lv, map, x, y, a, b)
end
function Survey.Gossip()
  if not (on("offers") and C_GossipInfo) then return end
  local avail, active = {}, {}
  for _, i in ipairs(C_GossipInfo.GetAvailableQuests and C_GossipInfo.GetAvailableQuests() or {}) do
    local q = DR.U.num(i.questID)
    if q and q > 0 then
      avail[#avail + 1] = format("%d:%s:%s", q, tostring(DR.U.num(i.questLevel) or ""),
        flags(DR.Plain(i.isTrivial), DR.U.num(i.frequency), DR.Plain(i.repeatable)))
    end
  end
  for _, i in ipairs(C_GossipInfo.GetActiveQuests and C_GossipInfo.GetActiveQuests() or {}) do
    local q = DR.U.num(i.questID)
    if q and q > 0 then active[#active + 1] = format("%d:%d", q, DR.Plain(i.isComplete) and 1 or 0) end
  end
  writeOffers(avail, active)
end
function Survey.Greeting()
  if not (on("offers") and GetNumAvailableQuests) then return end
  local avail, active = {}, {}
  for i = 1, DR.U.num(GetNumAvailableQuests()) or 0 do
    local trivial, freq, repeatable, _, q
    if GetAvailableQuestInfo then trivial, freq, repeatable, _, q = GetAvailableQuestInfo(i) end
    q = DR.U.num(q)
    if q and q > 0 then
      local lv = GetAvailableLevel and DR.U.num(GetAvailableLevel(i))
      avail[#avail + 1] = format("%d:%s:%s", q, tostring(lv or ""), flags(DR.Plain(trivial), DR.U.num(freq),
        DR.Plain(repeatable)))
    end
  end
  for i = 1, (GetNumActiveQuests and DR.U.num(GetNumActiveQuests())) or 0 do
    local q = GetActiveQuestID and DR.U.num(GetActiveQuestID(i))
    if q and q > 0 then
      local done = GetActiveTitle and select(2, GetActiveTitle(i))
      active[#active + 1] = format("%d:%d", q, DR.Plain(done) and 1 or 0)
    end
  end
  writeOffers(avail, active)
end
DR:On("GOSSIP_SHOW", function() Survey.Gossip() end)
DR:On("QUEST_GREETING", function() Survey.Greeting() end)

-- objectives: the objective areas on a map ----------------------------------
local qmLast = {} -- "quest:map" -> {x, y}, this session
function Survey.ScanMap(map)
  map = DR.U.num(map)
  if not (map and on("objectives") and C_QuestLog and C_QuestLog.GetQuestsOnMap) then return 0 end
  local ok, list = pcall(C_QuestLog.GetQuestsOnMap, map)
  if not ok or type(list) ~= "table" then return 0 end
  local out
  for _, e in ipairs(list) do
    local q, x, y = DR.U.num(e.questID), DR.U.num(e.x), DR.U.num(e.y)
    if q and x and y then
      x, y = x * 100, y * 100
      local key = q .. ":" .. map
      local o = qmLast[key]
      if not o or (x - o[1]) ^ 2 + (y - o[2]) ^ 2 >= Survey.MOVED ^ 2 then
        qmLast[key] = { x, y }
        out = out or {}
        out[#out + 1] = format("%d:%s:%s", q, num2(x), num2(y))
      end
    end
  end
  if not out then return 0 end
  Rec("qm", map, concat(out, ";"))
  return #out
end
function Survey.ResetMaps() qmLast = {} end
local mapPending = false
local function queueMap()
  if mapPending or not on("objectives") then return end
  mapPending = true
  C_Timer.After(0.3, DR.Safe("survey map", function()
    mapPending = false
    local W = _G.WorldMapFrame
    if not (W and W.IsShown and W:IsShown() and W.GetMapID) then return end
    local ok, m = pcall(W.GetMapID, W)
    if ok then Survey.ScanMap(m) end
  end))
end
local mapHooked = setmetatable({}, { __mode = "k" }) -- the map frames hooked (the game's one)
function Survey.HookMap(W)
  W = W or _G.WorldMapFrame
  if type(W) ~= "table" or mapHooked[W] then return W ~= nil and mapHooked[W] or false end
  mapHooked[W] = true
  if W.HookScript then pcall(W.HookScript, W, "OnShow", queueMap) end
  if W.HookScript and DR.ConfMap then pcall(W.HookScript, W, "OnShow", DR.ConfMap) end -- #1223
  if type(W.OnMapChanged) == "function" then pcall(hooksecurefunc, W, "OnMapChanged", queueMap) end
  return true
end
DR:On("PLAYER_LOGIN", function() Survey.HookMap() end)
DR:On("ADDON_LOADED", function(_, name) if name == "Blizzard_WorldMap" then Survey.HookMap() end end)
DR:On("ZONE_CHANGED_NEW_AREA", function()
  if on("objectives") and C_Map and C_Map.GetBestMapForUnit then Survey.ScanMap(C_Map.GetBestMapForUnit("player")) end
end)

-- taxi: the flight network at a flight master ---------------------------------
local function slotNodes(nodes)
  local bySlot = {}
  for _, n in ipairs(nodes) do
    local s, id = DR.U.num(n.slotIndex), DR.U.num(n.nodeID)
    if s and id then bySlot[s] = id end
  end
  return bySlot
end
local function hopsOf(slot, bySlot)
  if not (slot and type(GetNumRoutes) == "function" and type(TaxiGetNodeSlot) == "function") then return "" end
  local ok, k = pcall(GetNumRoutes, slot)
  k = ok and DR.U.num(k)
  if not k or k < 1 then return "" end
  local out = {}
  for h = 1, k do
    local ok2, s = pcall(TaxiGetNodeSlot, slot, h, false)
    out[h] = tostring(ok2 and bySlot[DR.U.num(s) or -1] or "")
  end
  return concat(out, "-")
end
function Survey.Taxi()
  if not (on("taxi") and C_TaxiMap and C_TaxiMap.GetAllTaxiNodes and GetTaxiMapID) then return false end
  local tm = DR.U.num(GetTaxiMapID())
  local ok, nodes = pcall(C_TaxiMap.GetAllTaxiNodes, tm)
  if not ok or type(nodes) ~= "table" or #nodes == 0 then return false end
  local bySlot = slotNodes(nodes)
  local parts, sig, here = {}, 0, nil
  for _, n in ipairs(nodes) do
    local id, st, p = DR.U.num(n.nodeID), DR.U.num(n.state), n.position
    if id then
      if st == 0 then here = id end
      sig = (sig * 31 + id * 4 + (st or 3)) % 2147483647
      local slot = DR.U.num(n.slotIndex)
      local fare, hops = "", ""
      if st == 1 and slot then
        if type(TaxiNodeCost) == "function" then
          local okc, c = pcall(TaxiNodeCost, slot)
          fare = tostring(okc and DR.U.num(c) or "")
        end
        hops = hopsOf(slot, bySlot)
      end
      local x, y = type(p) == "table" and DR.U.num(p.x), type(p) == "table" and DR.U.num(p.y)
      parts[#parts + 1] = format("%d:%s:%s:%s:%s:%s", id, tostring(st or ""), num2(x and x * 100), num2(y and y * 100),
        fare, hops)
    end
  end
  local npc = npcID("npc")
  local key = npc and tostring(npc) or ("n" .. tostring(here or tm))
  local seen = mem("tx")
  local e = seen and seen[key]
  if e and e.sig == sig and time() - (tonumber(e.t) or 0) < Survey.TAXI_EVERY then return false end
  if seen then remember(seen, key, { sig = sig, t = time() }, Survey.MAX_TAXI) end
  Rec("tx", npc, tm, here, concat(parts, ";"))
  return true
end
DR:On("TAXIMAP_OPENED", function() Survey.Taxi() end)

-- xpbuff: the XP buffs up at a hand-in -----------------------------------
-- "spell:pct:scope;..." (pct now, with its stacks), "0" when none is up, nil when off or unreadable
function DR.SurveyXPBuffs()
  if not on("xpbuff") then return nil end
  local XB = DR.XPBuff
  if not (XB and type(XB.active) == "table" and XB.aurasOk) then return nil end
  local st = XB.Store and XB.Store() or {}
  local parts = {}
  for id, a in pairs(XB.active) do
    local rec = type(st) == "table" and st[id]
    local full = type(rec) == "table" and tonumber(rec.pct)
    if full then
      local pct = full * (tonumber(a.stacks) or 1) / (tonumber(rec.stacks) or 1)
      parts[#parts + 1] = format("%s:%s:%s", tostring(a.spell or rec.spell or id), num2(pct), tostring(rec.scope or ""))
    end
  end
  if #parts == 0 then return "0" end
  sort(parts)
  return concat(parts, ";")
end

-- respawn: a mob you killed seen again ----------------------------------------
Survey.RESPAWN_WATCH = 900  -- s a kill is watched for its respawn
Survey.RESPAWN_YD = 40      -- yd from the kill's spot you stand in at the sighting
Survey.RESPAWN_EVERY = 60   -- s between two rs of one NPC
Survey.MAX_KILLS, Survey.MAX_RS = 40, 200 -- kills watched at once; rs per session
local kills, alive, rsLast = {}, {}, {} -- npc -> {kill, ...}; npc -> {[spawn] = true}; npc -> GetTime of its last rs
local nKills, nRs = 0, 0
function Survey.ResetRespawns() kills, alive, rsLast, nKills, nRs = {}, {}, {}, 0, 0 end
-- a creature's NPC ID and its GUID (plain), else nil
local function creature(unit)
  local guid = UnitGUID and DR.Plain(UnitGUID(unit))
  if type(guid) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", guid)
  if kind ~= "Creature" then return nil end
  return tonumber(id), guid
end
local function serverTime()
  local v = GetServerTime and DR.U.num(GetServerTime())
  return v or time()
end
local function dropKill(npc, ks, i)
  table.remove(ks, i)
  nKills = nKills - 1
  if #ks == 0 then kills[npc], alive[npc] = nil, nil end
end
local function prune(now)
  for npc, ks in pairs(kills) do
    for i = #ks, 1, -1 do
      if now - ks[i].t > Survey.RESPAWN_WATCH then dropKill(npc, ks, i) end
    end
  end
end
-- the kill of mob (CHAT_MSG_COMBAT_XP_GAIN's name): the dead target of that name is watched, with the spawn numbers
-- of its kind in view now (alive before the kill, so never its respawn)
function Survey.Killed(mob)
  if not on("respawn") or not (UnitExists and DR.Plain(UnitExists("target"))) then return false end
  if not (DR.Plain(UnitIsDead("target")) and DR.Plain(UnitName("target")) == mob) then return false end
  local npc, guid = creature("target")
  local sp = npc and Survey.SpawnOf(guid)
  if not sp then return false end
  local now = GetTime()
  prune(now)
  local map, x, y = Pos()
  if nKills >= Survey.MAX_KILLS or not (map and x and y) then return false end
  local ks = kills[npc] or {}
  kills[npc] = ks
  ks[#ks + 1] = { sp = sp, t = now, st = serverTime(), map = map, x = x, y = y }
  nKills = nKills + 1
  local al = alive[npc] or {}
  alive[npc] = al
  al[sp] = true
  for _, p in ipairs(DR.Plates()) do
    if p.npc == npc and p.guid then
      local s = Survey.SpawnOf(p.guid)
      if s then al[s] = true end
    end
  end
  return true
end
-- a unit come into view (a nameplate or the target): a watched NPC alive with a new spawn number near its kill
function Survey.Seen(unit)
  if next(kills) == nil or not on("respawn") then return false end
  local npc, guid = creature(unit)
  local ks = npc and kills[npc]
  if not ks then return false end
  local sp, al = Survey.SpawnOf(guid), alive[npc]
  if not sp or al[sp] or DR.Plain(UnitIsDead(unit)) then return false end
  local now = GetTime()
  if nRs >= Survey.MAX_RS or now - (rsLast[npc] or -1e9) < Survey.RESPAWN_EVERY then return false end
  local map, x, y = Pos()
  local best, bd
  for i = #ks, 1, -1 do
    local k = ks[i]
    if now - k.t > Survey.RESPAWN_WATCH then
      dropKill(npc, ks, i)
    else
      local d = DR.Geo and DR.Geo.Dist(map, x, y, k.map, k.x, k.y)
      if d and d <= Survey.RESPAWN_YD and (not bd or d < bd) then best, bd = k, d end
    end
  end
  if not best then return false end
  al[sp] = true
  for i = #ks, 1, -1 do if ks[i] == best then dropKill(npc, ks, i) end end
  rsLast[npc], nRs = now, nRs + 1
  Rec("rs", npc, floor(now - best.t + 0.5), best.map, best.x, best.y, best.sp, sp, floor(bd + 0.5), best.st)
  return true
end
DR:On("CHAT_MSG_COMBAT_XP_GAIN", function(_, msg)
  msg = DR.Plain(msg)
  local mob = type(msg) == "string" and msg:match("^(.+) dies, you gain %d+ experience")
  if mob then Survey.Killed(mob) end
end)
DR:On("NAME_PLATE_UNIT_ADDED", function(_, unit)
  unit = DR.Plain(unit)
  if type(unit) == "string" then Survey.Seen(unit) end
end)
DR:On("PLAYER_TARGET_CHANGED", function() Survey.Seen("target") end)

-- shops: vendor stock and trainer lists -------------------------------------
Survey.BAND = 10            -- levels: a vendor or trainer is written once per NPC per band
Survey.MAX_ITEMS, Survey.MAX_SERVICES = 150, 250
local function band(lv) return floor((tonumber(lv) or 0) / Survey.BAND) end
local function clean(s) return (tostring(s or ""):gsub("[:;,|]", " ")):sub(1, 40) end
-- once per NPC per band: true when this NPC's list is to be written now (and remembered as written)
local function due(part, npc, sig)
  local seen, lv = mem(part), DR.U.level()
  local key, b = tostring(npc), band(lv)
  local e = seen and seen[key]
  if e and e.b == b and (sig == nil or e.sig == sig) then return false end
  if seen then remember(seen, key, { b = b, sig = sig, t = time() }, Survey.MAX_NPCS) end
  return true, lv
end
local function merchantItem(i)
  local _, price, stack, left = DR.U.merchantItem(i)
  return price, stack, left
end
function Survey.Merchant(npc)
  if not (on("shops") and GetMerchantNumItems and GetMerchantItemID) then return false end
  npc = npc or npcID("npc")
  local n = npc and DR.U.call(GetMerchantNumItems)
  if not (n and n > 0) then return false end
  local parts, sig = {}, 0
  for i = 1, math.min(n, Survey.MAX_ITEMS) do
    local item = DR.U.call(GetMerchantItemID, i)
    item = DR.U.num(item)
    if item then
      local price, stack, left = merchantItem(i)
      sig = (sig * 31 + item) % 2147483647
      parts[#parts + 1] = format("%d:%s:%s:%s", item, tostring(price or ""), tostring(stack or ""),
        (left and left >= 0) and tostring(left) or "")
    end
  end
  if #parts == 0 then return false end
  local ok, lv = due("vs", npc, sig)
  if not ok then return nil end
  local map, x, y = Pos()
  Rec("vs", npc, lv, map, x, y, concat(parts, ";"))
  return true
end
local TYPE = { available = "a", unavailable = "u", used = "s" }
-- one service: name, type letter, and the rank text (DR.U.trainerService reads either return order)
local function service(i)
  local ok, a, b, c, d, e = pcall(GetTrainerServiceInfo, i)
  if not ok then return nil end
  local name, t, rank = DR.U.trainerService(a, b, c, d, e)
  return name, t and TYPE[t], rank
end
function Survey.Trainer(npc)
  if not (on("shops") and GetNumTrainerServices and GetTrainerServiceInfo) then return false end
  npc = npc or npcID("npc")
  local n = npc and DR.U.num(DR.U.call(GetNumTrainerServices))
  if not (n and n > 0) then return false end
  local trade = DR.U.call(IsTradeskillTrainer) and 1 or 0
  local used = DR.U.call(GetTrainerServiceTypeFilter, "used") and 1 or 0
  local parts, line = {}, nil
  for i = 1, math.min(n, Survey.MAX_SERVICES) do
    local name, t, rank = service(i)
    if type(name) == "string" and t then
      local lvl = DR.U.num(DR.U.call(GetTrainerServiceLevelReq, i))
      local cost = DR.U.num(DR.U.call(GetTrainerServiceCost, i))
      local skill
      if GetTrainerServiceSkillReq then
        local okS, _, r = pcall(GetTrainerServiceSkillReq, i)
        skill = okS and DR.U.num(r) or nil
      end
      if trade == 1 and not line then line = DR.U.call(GetTrainerServiceSkillLine, i) end
      local label = ""
      if trade == 1 then label = clean(rank and rank ~= "" and (name .. " " .. rank) or name) end
      parts[#parts + 1] = format("%s:%s:%s:%s:%s", tostring(lvl or ""), tostring(cost or ""), t,
        (skill and skill > 0) and tostring(skill) or "", label)
    end
  end
  if #parts == 0 then return false end
  local ok, lv = due("tl", npc)
  if not ok then return nil end
  local map, x, y = Pos()
  Rec("tl", npc, lv, map, x, y, trade, used, type(line) == "string" and clean(line) or nil, concat(parts, ";"))
  return true
end
-- the lists fill after the window opens (TRAINER_SHOW's count is 0, 1 s later full): read at +1 s, again at +3 s
-- when still empty (Merchant and Trainer: true written, nil already written this band, false nothing to read)
local shopOpen = {}
local function later(kind, fn, npc)
  local function try(again)
    if shopOpen[kind] ~= npc or fn(npc) ~= false or not again then return end
    C_Timer.After(2, DR.Safe("survey " .. kind, function() try(false) end))
  end
  C_Timer.After(1, DR.Safe("survey " .. kind, function() try(true) end))
end
DR:On("MERCHANT_SHOW", function()
  local npc = on("shops") and npcID("npc")
  shopOpen.vs = npc
  if npc then later("vs", Survey.Merchant, npc) end
end)
DR:On("MERCHANT_CLOSED", function() shopOpen.vs = nil end)
DR:On("TRAINER_SHOW", function()
  local npc = on("shops") and npcID("npc")
  shopOpen.tl = npc
  if npc then later("tl", Survey.Trainer, npc) end
end)
DR:On("TRAINER_CLOSED", function() shopOpen.tl = nil end)
-- indoors, dense: building changes and finer positions (#304) ---------------
local indoorsNow -- last IsIndoors reading: true, false, or nil when unknown
local function readIndoors()
  if not IsIndoors then return nil end
  local ok, v = pcall(IsIndoors)
  v = ok and DR.Plain(v)
  if v == nil then return nil end
  return v and true or false
end
-- Writes io when IsIndoors changed since the last look; returns the current reading
function Survey.IndoorsCheck()
  local v = readIndoors()
  if v == nil then return nil end
  if on("indoors") and indoorsNow ~= nil and v ~= indoorsNow then Rec("io", v and 1 or 0, Pos()) end
  indoorsNow = v
  return v
end
DR:On("ZONE_CHANGED_INDOORS", function() if on("indoors") then Survey.IndoorsCheck() end end)
DR:On("ZONE_CHANGED", function() if on("indoors") then Survey.IndoorsCheck() end end)
DR:On("PLAYER_ENTERING_WORLD", function() indoorsNow = nil; if on("indoors") then Survey.IndoorsCheck() end end)
-- The position ticker's call (1 s): the seconds due for the next p record, shortened while moving indoors or in a
-- capital when "dense" is on; also catches an IsIndoors change the zone events missed
function Survey.Due(due, map, moving)
  if not (on("indoors") or on("dense")) then return due end
  local ind = Survey.IndoorsCheck()
  if moving and on("dense") and due > Survey.DENSE_S and (ind or Survey.CAPITALS[map]) then return Survey.DENSE_S end
  return due
end

-- The Data page's survey rows (settings/Data.lua): a heading, then one switch per item.
function Survey.Rows()
  local rows = { { head = "Survey: checks of the world data (stays on this PC)" } }
  for _, it in ipairs(Survey.ITEMS) do
    local key = it.key
    rows[#rows + 1] = { key = "survey." .. key, kind = "check", scope = "account", label = it.label,
      tip = "What the recorder adds to check DingRush's world data against the game. It stays on this PC.",
      get = function() return on(key) end, set = function(v) Survey.Set(key, v) end }
  end
  return rows
end

-- Stage 3: cheap checks near the plan's next stays (#267). One line is one thing to do. A map already opened this
-- session and an NPC already remembered are left out. The copy's own list is tools/survey.py --next.
local NEXT_STAYS = 3

local function mapSeen(map)
  local suf = ":" .. tostring(map)
  for k in pairs(qmLast) do
    if type(k) == "string" and k:sub(-#suf) == suf then return true end
  end
end
local function talked(id)
  local L = DingRushLog
  local qg = type(L) == "table" and type(L.survey) == "table" and L.survey.qg
  return type(qg) == "table" and qg[tostring(id)] ~= nil
end
local function giverId(q)
  local Q = DR.Data.Quests()
  if not (type(Q) == "table" and type(Q.Get) == "function") then return nil end
  local ok, sb = pcall(Q.Get, q, "startedBy")
  local ids = ok and type(sb) == "table" and sb[1]
  if type(ids) ~= "table" then return nil end
  local id = ids[1]
  if type(id) ~= "number" then
    for _, v in pairs(ids) do if type(v) == "number" then id = v break end end
  end
  return type(id) == "number" and id or nil
end
local function giverName(id)
  local db = _G.NpcDB
  if not (id and type(db) == "table" and type(db.Get) == "function") then return nil end
  local ok, v = pcall(db.Get, id, "name")
  return ok and type(v) == "string" and v ~= "" and v or nil
end

function Survey.Next(plan, limit)
  limit = tonumber(limit) or 6
  local lines = {}
  if type(plan) ~= "table" or type(plan.stays) ~= "table" then return lines end
  if not (Survey.On("objectives") or Survey.On("offers")) then return lines end
  local n = #plan.stays
  local c = tonumber(plan.cur)
  local i0 = (c and c >= 1 and c <= n and type(plan.stays[floor(c)]) == "table") and floor(c) or 1
  local seenMap, seenNpc, stays = {}, {}, 0
  for i = i0, n do
    local s = plan.stays[i]
    if type(s) == "table" and not s.done and s.map and not seenMap[s.map] then
      seenMap[s.map], stays = true, stays + 1
      local z = DR.ZoneName(s.map)
      if Survey.On("objectives") and not mapSeen(s.map) and #lines < limit then
        lines[#lines + 1] = "Open the map in " .. z
      end
      if Survey.On("offers") and type(s.quests) == "table" and #lines < limit then
        for _, q in ipairs(s.quests) do
          local id = giverId(q)
          if id and not seenNpc[id] and not talked(id) then
            seenNpc[id] = true
            local who = giverName(id)
            lines[#lines + 1] = who and ("Talk to " .. who) or ("Talk to a quest giver in " .. z)
            break
          end
        end
      end
      if stays >= NEXT_STAYS then break end
    end
  end
  while #lines > limit do lines[#lines] = nil end
  return lines
end

function Survey.Command()
  local p = DR.PlanPage and DR.PlanPage.Record and DR.PlanPage.Record()
  if not p then DR.Print("survey: no plan yet") return end
  if not (Survey.On("objectives") or Survey.On("offers")) then
    DR.Print("survey: objective areas and offered quests are off (Esc > Options > AddOns > DingRush > Data, Survey)")
    return
  end
  local lines = Survey.Next(p, 6)
  if #lines == 0 then DR.Print("survey: nothing cheap left near the next stays") return end
  DR.Print("survey: what to check next")
  for _, l in ipairs(lines) do DR.Print("  " .. l) end
end
if type(DR.commands) == "table" then DR.commands.survey = Survey.Command end
if type(DR.COMMAND_HELP) == "table" then
  DR.COMMAND_HELP.survey = "- what to check next, near the plan's stays"
end
