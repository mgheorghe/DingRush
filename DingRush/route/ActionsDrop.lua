-- Actions, drop buff items (#883): a log quest whose open item objective drops from mobs (Unstable Magic's motes)
-- and whose source item you hold has that item used where those mobs spawn (Arcane Censer), until its buff is up.
local _, DR = ...
local Actions = DR.Actions
local ipairs, pairs, type, tonumber, tostring, next = ipairs, pairs, type, tonumber, tostring, next
local max = math.max

local function itemCount(id)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  if not f then return 0 end
  local ok, n = pcall(f, id)
  return ok and tonumber(n) or 0
end

-- The mobs item drops from for quest q: QuestieDB's (Live's ob.npcs) and the curated itemDrops (DingRush_Quests).
local function dropMobs(q, ob, out)
  for _, id in ipairs(type(ob.npcs) == "table" and ob.npcs or {}) do
    if tonumber(id) then out[tonumber(id)] = true end
  end
  local deps = DR.Data and DR.Data.world and DR.Data.world.questdeps
  local d = type(deps) == "table" and deps[q]
  local cur = type(d) == "table" and d.curated
  for _, e in ipairs(type(cur) == "table" and type(cur[4]) == "table" and cur[4] or {}) do
    if type(e) == "table" and tonumber(e[1]) == ob.item and e[2] == "npc" and tonumber(e[3]) then
      out[tonumber(e[3])] = true
    end
  end
end

-- Where you are: the UiMap (nil when secret) and the instance map id inside an instance (nil outside).
local function whereNow()
  local map = DR.Pos()
  local inst
  if IsInInstance and DR.Plain(IsInInstance()) then
    local ok, _, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
    inst = ok and tonumber(DR.Plain(id)) or nil
  end
  return map, inst
end

-- Does one of the mobs spawn on map (its QuestieDB spawns' UiMap) or in instance inst (cMaNGOS instance spawns)?
local uiOfArea = {}
local function spawnsHere(mobs, map, inst)
  -- #1116: the spawns ship with the dungeon map, which loads on entering an instance (inst: inside one)
  if inst and not DR.DungeonSpawns and DR.Dungeon and DR.Dungeon.LoadMap then DR.Dungeon.LoadMap() end
  local DS = inst and DR.DungeonSpawns and DR.DungeonSpawns[inst]
  local NDB, D = _G.NpcDB, DR.Data
  for npc in pairs(mobs) do
    if type(DS) == "table" and DS[npc] then return true end
    if map and NDB and NDB.Get and D and D.AreaUi then
      local ok, sp = pcall(NDB.Get, npc, "spawns")
      for area in pairs(ok and type(sp) == "table" and sp or {}) do
        if D.AreaUi(area, uiOfArea) == map then return true end
      end
    end
  end
  return false
end

-- Is the item's buff on you? true / false, or nil when the auras can't be read (secret, no API, no spell).
local function buffUp(item)
  local f = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  if not f then return nil end
  local ok, name, sid = pcall(f, item)
  name, sid = ok and DR.Plain(name) or nil, ok and tonumber(DR.Plain(sid)) or nil
  if not (name or sid) then return nil end
  local A = C_UnitAuras
  if type(A) ~= "table" or DR.U.aurasSecret() then return nil end
  if A.GetAuraDataByIndex then
    for i = 1, 40 do
      if DR.U.aurasSecret(i, "HELPFUL") then return nil end
      local okA, a = pcall(A.GetAuraDataByIndex, "player", i, "HELPFUL")
      if not okA then return nil end
      if type(a) ~= "table" then return false end
      local an, ai = DR.Plain(a.name), tonumber(DR.Plain(a.spellId))
      if (sid and ai == sid) or (name and an == name) then return true end
    end
    return false
  end
  if sid and A.GetPlayerAuraBySpellID then
    local okA, a = pcall(A.GetPlayerAuraBySpellID, sid)
    if not okA then return nil end
    return type(a) == "table"
  end
  return nil
end

Actions.BuffUp = buffUp -- (#1344)

-- Per quest and place: the drop mobs spawn here (static data, kept); per quest and item: its use action (one table, so
-- the big button's label and refresh see the same pick).
local here, acts = {}, {}
local function onMobsMap(q, ob, map, inst)
  local key = q .. ":" .. ob.item .. ":" .. tostring(map) .. ":" .. tostring(inst)
  local v = here[key]
  if v == nil then
    local mobs = {}
    dropMobs(q, ob, mobs)
    v = next(mobs) ~= nil and spawnsHere(mobs, map, inst)
    if v or (_G.NpcDB and DR.Data.ZonesReady()) then here[key] = v end -- (else asked again once Questie is up, #1326)
  end
  return v
end
local function actionOf(q, item)
  local a = acts[q]
  if a and a.item == item then return a end
  local nm = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
  a = { q = q, kind = "use", item = item, drop = true, label = nm, verb = "Use", text = "Use " .. (nm or "the quest item"),
    where = "place not known" }
  acts[q] = a
  return a
end

-- #883: the use action of the first log quest of this shape, held in your bags, while you are where its drop mobs
-- spawn and its buff is not up (shown when the buff can't be read). -> a or nil
function Actions.DropUse()
  local n = Actions.UseQuests()
  if n == 0 then return nil end
  local log = DR.Live and DR.Live.logOpen
  if type(log) ~= "table" then return nil end
  local map, inst = whereNow()
  if not (map or inst) then return nil end
  for i = 1, n do
    local q = Actions.UseQuestAt(i)
    local item = q and Actions.UseItem(q)
    if item and itemCount(item) > 0 then
      for _, ob in ipairs(type(log[q]) == "table" and log[q] or {}) do
        local have, need = tonumber(ob.have) or 0, tonumber(ob.need) or 1
        if ob.item and ob.item ~= item and have < need and onMobsMap(q, ob, map, inst) then
          if buffUp(item) ~= true then return actionOf(q, item) end
          break
        end
      end
    end
  end
  return nil
end

-- #1327: a dungeon's quest items used on what no data places (Egan's Blaster on Stratholme's ghosts).
local ELSEWHERE = { [12339] = true } -- Vaelan's Gift: a Blackrock Spire quest's item, used in Dustwallow Marsh
local ref = {}
-- Does the objective wait for a place whose distance is known? One of several uses has its targets all over.
local function waitsForPlace(q, ob, map, x, y)
  if (tonumber(ob.need) or 1) > 1 or not (map and x and y and DR.Place and DR.Place.Nearest) then return false end
  ref.map, ref.x, ref.y = map, x, y
  local _, d = DR.Place.Nearest(q, ref)
  return d ~= nil and d < 1e9
end
-- The use action of a log quest of the dungeon you are in, all through it: the quest with the most left to do (then the
-- lowest id), an item objective's after the others. Drop quests are DropUse's, known places NearUse's. -> a or nil
function Actions.DungeonUse()
  if not (IsInInstance and DR.Plain((IsInInstance()))) then return nil end
  local n, RP = Actions.UseQuests(), DR.Replan
  local log = DR.Live and DR.Live.logOpen
  if n == 0 or type(log) ~= "table" or not (RP and RP.QuestDungeon) then return nil end
  local map, inst = whereNow()
  local _, x, y = DR.Pos()
  local bq, bItem, bLeft
  for i = 1, n do
    local q = Actions.UseQuestAt(i)
    local item = q and Actions.UseItem(q)
    local ok, _, inside = pcall(RP.QuestDungeon, q)
    if item and ok and inside and not ELSEWHERE[item] then
      local left
      for _, ob in ipairs(type(log[q]) == "table" and log[q] or {}) do
        local todo = (tonumber(ob.need) or 1) - (tonumber(ob.have) or 0)
        if ob.item and ob.item ~= item and onMobsMap(q, ob, map, inst) then left = nil break end
        if todo > 0 and not waitsForPlace(q, ob, map, x, y) then
          left = max(left or 0, ob.item and todo / 1000 or todo)
        end
      end
      if left and (not bq or left > bLeft or (left == bLeft and q < bq)) then bq, bItem, bLeft = q, item, left end
    end
  end
  return bq and actionOf(bq, bItem) or nil
end
