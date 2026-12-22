-- Item scan (#711): asks the server about each id of DR.ScanIds (gear with no known source) and keeps the answer in
-- DingRushDB.itemScan.items; /dr itemscan [stop | status | reset]. tools/item_scan.py import reads it.
local _, DR = ...
local Scan = DR.Scan or {}
DR.Scan = Scan

local pcall, type, pairs, tostring, format = pcall, type, pairs, tostring, string.format

-- the throttle: ids asked per step, seconds between steps, open requests at most, seconds before an ask counts lost
Scan.K = { BATCH = 25, STEP = 0.25, INFLIGHT = 60, WAIT = 15, TRIES = 2, SKIP = 2000, RESUME = 10 }
local K = Scan.K
Scan.inflight, Scan.nIn, Scan.cursor, Scan.ticking = {}, 0, 1, false

local function say(msg) DR.Print("item scan: " .. msg) end

-- the saved state, made on first use; nil before the SavedVariables load
function Scan.State()
  local d = DingRushDB
  if type(d) ~= "table" then return nil end
  local s = d.itemScan
  if type(s) ~= "table" then s = {}; d.itemScan = s end
  if type(s.items) ~= "table" then s.items = {} end
  return s
end

local function busy()
  return (InCombatLockdown and InCombatLockdown()) and true or DR.U.flag(UnitAffectingCombat)
end

-- what the client holds for an id now, or nil while it is not loaded
function Scan.Info(id)
  local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if type(f) ~= "function" then return nil end
  local ok, name, _, q, ilvl, req, _, _, _, equip, _, sell, cls, sub, bind = pcall(f, id)
  if not ok or type(name) ~= "string" or name == "" then return nil end
  return { name = name, quality = q, ilvl = ilvl, req = req, equip = equip ~= "" and equip or nil, sell = sell,
    class = cls, subclass = sub, bind = bind }
end

local function request(id)
  local f = (C_Item and C_Item.RequestLoadItemDataByID) or RequestLoadItemDataByID
  if type(f) == "function" then pcall(f, id) end
end

-- exists: true (the server sent it), false (the server has no such item), nil (no answer)
function Scan.Record(id, exists)
  local s = Scan.State()
  if not s then return end
  local rec = exists and Scan.Info(id) or {}
  rec.server = exists
  rec.noanswer = exists == nil or nil
  rec.at = time()
  local de = C_Item and C_Item.DoesItemExistByID
  if type(de) == "function" then
    local ok, v = pcall(de, id)
    if ok and type(v) == "boolean" then rec.client = v end
  end
  s.items[id] = rec
end

function Scan.Done(id, exists)
  if Scan.inflight[id] then Scan.inflight[id], Scan.nIn = nil, Scan.nIn - 1 end
  Scan.Record(id, exists)
end

function Scan.Counts()
  local s, c = Scan.State(), { yes = 0, no = 0, lost = 0, ids = 0, left = 0 }
  local list = DR.ScanIds and DR.ScanIds.ids or {}
  c.ids = #list
  if not s then return c end
  for _, id in pairs(list) do
    local r = s.items[id]
    if not r or r.server == nil then c.left = c.left + 1 end
  end
  for _, r in pairs(s.items) do
    if r.server == true then c.yes = c.yes + 1 elseif r.server == false then c.no = c.no + 1 else c.lost = c.lost + 1 end
  end
  return c
end

local function finish(s)
  s.running, s.finished = false, time()
  local c = Scan.Counts()
  say(format("done: %d on the server, %d not, %d no answer. /reload, then py -3.14 tools/item_scan.py import",
    c.yes, c.no, c.lost))
end

local tick
local function schedule(d)
  if Scan.ticking then return end
  Scan.ticking = true
  C_Timer.After(d, tick)
end

-- open asks past WAIT: read the client once more, ask again, or record no answer after TRIES
local function expire(now)
  for id, p in pairs(Scan.inflight) do
    if now - p.t > K.WAIT then
      if Scan.Info(id) then Scan.Done(id, true)
      elseif p.n < K.TRIES then p.n, p.t = p.n + 1, now; request(id)
      else Scan.Done(id, nil) end
    end
  end
end

local function step()
  Scan.ticking = false
  local s = Scan.State()
  if not (s and s.running) then return end
  if busy() then schedule(1) return end
  local now = GetTime()
  expire(now)
  local ids = DR.ScanIds and DR.ScanIds.ids or {}
  local n, asked, looked = #ids, 0, 0
  while asked < K.BATCH and Scan.nIn < K.INFLIGHT and Scan.cursor <= n and looked < K.SKIP do
    local id = ids[Scan.cursor]
    Scan.cursor, looked = Scan.cursor + 1, looked + 1
    local r = s.items[id]
    if not (r and r.server ~= nil) and not Scan.inflight[id] then
      asked = asked + 1
      if Scan.Info(id) then Scan.Record(id, true)
      else
        Scan.inflight[id], Scan.nIn = { t = now, n = 1 }, Scan.nIn + 1
        request(id)
      end
    end
  end
  s.at = Scan.cursor
  if Scan.cursor > n and Scan.nIn == 0 then finish(s) return end
  schedule(K.STEP)
end
tick = DR.Safe("item scan", step)

-- starts or resumes (every id without an answer is asked); false and why when it cannot
function Scan.Start()
  local s = Scan.State()
  if not s then return false, "the saved variables are not loaded yet" end
  local list = DR.ScanIds
  if not (type(list) == "table" and type(list.ids) == "table" and #list.ids > 0) then
    return false, "no id list in this build (py -3.14 tools/item_scan.py ids)"
  end
  s.list, s.running, s.started = list.made, true, s.started or time()
  Scan.cursor, Scan.inflight, Scan.nIn = 1, {}, 0
  schedule(0)
  return true
end

function Scan.Stop()
  local s = Scan.State()
  if s then s.running = false end
  Scan.inflight, Scan.nIn = {}, 0
end

-- a "no such item" is asked once more before it counts: one answer could be the server's throttle
local function onLoad(_, id, ok)
  local p = Scan.inflight[id]
  if not p then return end
  if ok or (p.no and p.n >= K.TRIES) then Scan.Done(id, ok and true or false) return end
  p.no = true
  if p.n < K.TRIES then p.n, p.t = p.n + 1, GetTime(); request(id) end
end
DR:On("ITEM_DATA_LOAD_RESULT", onLoad)
DR:On("GET_ITEM_INFO_RECEIVED", onLoad)

-- a scan left running at the last logout or reload goes on by itself
DR:On("PLAYER_ENTERING_WORLD", function()
  local s = Scan.State()
  if Scan.resumed or not (s and s.running) then return end
  Scan.resumed = true
  C_Timer.After(K.RESUME, DR.Safe("item scan resume", function()
    if Scan.Start() then say(format("resumed, %d ids left. /dr itemscan stop stops it", Scan.Counts().left)) end
  end))
end)

local function command(rest)
  local w = tostring(rest or ""):lower():match("^%s*(%S*)")
  local s = Scan.State()
  if w == "stop" then
    Scan.Stop()
    say("stopped; /dr itemscan goes on where it stopped")
  elseif w == "reset" then
    Scan.Stop()
    if s then s.items, s.started, s.finished, s.at = {}, nil, nil, nil end
    say("forgot every answer")
  elseif w == "status" then
    local c = Scan.Counts()
    say(format("%d ids, %d left; %d on the server, %d not, %d no answer; %s", c.ids, c.left, c.yes, c.no, c.lost,
      s and s.running and format("running (%d asked)", Scan.nIn) or "not running"))
  else
    local ok, why = Scan.Start()
    if not ok then say(why) return end
    local c = Scan.Counts()
    say(format("asking the server about %d of %d ids (waits out combat). /dr itemscan stop stops it", c.left, c.ids))
  end
end

DR.commands.itemscan = command
DR.COMMAND_HELP.itemscan = "[stop | status | reset] - ask the server about each gear item with no known source (#711)"
DR.COMMAND_ARGS.itemscan = { words = { "stop", "status", "reset" }, usage = "stop | status | reset" }
