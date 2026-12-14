-- Recorder, "this is wrong" (#646): wr = the NOW step the player calls wrong; wr2 = what they did in the next 120 s.
local _, DR = ...
local Recorder = DR.Recorder
local Rec = Recorder._.Rec
local K = Recorder.K
local format = string.format
K.WRONG_WATCH = 120 -- s watched after a click
K.WRONG_KEEP = 20 -- clicks kept for /dr report and /dr wrong
K.WRONG_DID = 4 -- events kept as what they did instead

local WATCH = { qa = "accept", qt = "turnin", k = "kill", z = "zone", fs = "flight" }
local watching = {}

-- Called from DR:Rec for every record: the first events of each open watch.
function DR.WrongHook(kind, a1)
  local w = WATCH[kind]
  if not w or #watching == 0 then return end
  local s = w .. ":" .. tostring(a1 or ""):gsub("[;,:]", " ")
  for _, c in ipairs(watching) do
    local n = #c.did
    if n < K.WRONG_DID and c.did[n] ~= s then c.did[n + 1] = s end
  end
end

local function done(c)
  for i, x in ipairs(watching) do if x == c then table.remove(watching, i) break end end
  if #watching == 0 then DR.recWrong = nil end
  local did = table.concat(c.did, ";")
  c.rec.did = did
  Rec("wr2", K.WRONG_WATCH, did)
end

-- The click: record the step, say so in one line, watch what comes next. No protected call.
function DR:WrongClick()
  if not self.session then return end
  local N = DR.Nav
  local ok, s = pcall(function() return N and N.Current and N:Current() end)
  s = ok and type(s) == "table" and s or {}
  local map, x, y = DR.Pos()
  local lv = UnitLevel and tonumber(DR.Plain(UnitLevel("player")))
  local name = s.npc or s.name or s.area
  Rec("wr", s.type or "none", s.q, name, map, x, y, lv)
  local log = DingRushLog
  local rec = { t = time(), kind = s.type, q = s.q, name = name and tostring(name) or nil, map = map, lv = lv }
  if log then
    log.wrong = log.wrong or {}
    log.wrong[#log.wrong + 1] = rec
    while #log.wrong > K.WRONG_KEEP do table.remove(log.wrong, 1) end
  end
  local c = { did = {}, rec = rec }
  watching[#watching + 1] = c
  DR.recWrong = DR.WrongHook
  C_Timer.After(K.WRONG_WATCH, DR.Safe("wrong watch", function() done(c) end))
  DR.Print("Noted: that step looked wrong. Thanks.")
end

DR.commands.wrong = function()
  local w = DingRushLog and DingRushLog.wrong
  if not w or #w == 0 then DR.Print("No \"this is wrong\" clicks yet.") return end
  for i = math.max(1, #w - 4), #w do
    local r = w[i]
    DR.Print(format("%s: %s %s, then: %s", date("%m-%d %H:%M", r.t or 0), tostring(r.kind or "no step"),
      tostring(r.name or r.q or ""), r.did and r.did ~= "" and r.did or "(nothing seen)"))
  end
end
