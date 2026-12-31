-- Recorder, part 2/5 (#153): advice, outcomes, clicks, the arrow (#43).
local _, DR = ...
local Recorder = DR.Recorder
local tonumber, GetTime = tonumber, GetTime
-- the earlier parts' locals (Recorder._)
local Rec, npcID, HEARTHSTONE_SPELL = Recorder._.Rec, Recorder._.npcID, Recorder._.HEARTHSTONE_SPELL
local routeStep = Recorder._.routeStep
-- Advice, outcomes, clicks, overrides and the arrow (#43). Callers use DR:Advice(kind, key, text, target), DR:AdviceDone(key|kind,
-- outcome), AdviceHit(field, value), RecUI(what, arg), Override(kind, q, step), Arrow(target), AdviceScan(Nav).
-- target: a table {npc, obj, q, item, recipe, map, x, y} (any of them) or nil.
local format, floor = string.format, math.floor
local K = Recorder.K
K.ADVICE_GONE = 15 -- s unseen: no longer shown
K.ADVICE_IGNORE = 30 -- s shown: long enough to act on (gone unfollowed sooner = expired)
K.ADVICE_NEAR = 30 -- yd from the target: followed
K.ADVICE_PER_MIN = 20 -- ad records per minute at most (a runaway producer can't flood the log)
K.OV_HOLD = 60 -- s: the same override (kind, quest) is written once
K.ROUTER_RECENT = 15 -- s: a route arrow this soon after a router switch is the router's
K.TEXT_MAX = 80 -- bytes of advice text kept
K.REFUSE_MAX = 200
K.CRAFT_IDLE = 8
K.ECON_QUIET = 3 -- s without a change of that kind: one record for the batch
K.LOOT_SUM = 300 -- s: looted money is summed over 5 minutes
K.LOOT_GRACE = 3 -- s after the loot window closed: still its loot
K.QUEST_WINDOW = 3 -- s around a turn-in: its reward money
K.TAXI_WINDOW = 5 -- s after TakeTaxiNode: a loss is the fare
K.REPAIR_WINDOW = 3 -- s after RepairAllItems: a loss that fits the owed cost is the repair
K.MAIL_WINDOW = 5 -- s after TakeInboxMoney / AutoLootMailItem: the mail's money
K.AH_WINDOW = 10 -- s after a post or bid
K.CREDIT_LIFE = 15 -- s a CHAT_MSG_MONEY amount waits for its PLAYER_MONEY delta
K.MO_EVERY = 900 -- s between mo records

-- Advice the player can overrule by doing something else.
local OVERRIDABLE = { errand = true, town = true, ["here-pick"] = true, ["defer-stop"] = true,
  ["grind-offer"] = true, ["leave-offer"] = true }
-- ui "what" -> the advice kind it follows
local UI_FOLLOWS = { mail = "mail", equip = "gear", buy = "buy", drop = "drop", sell = "sell",
  ["hearth-button"] = "hearth", ["prof-click"] = "craft" }

local function cut(s, n)
  if #s <= n then return s end
  local i = n
  while i > 0 do -- never split a UTF-8 character
    local b = s:byte(i + 1)
    if not b or b < 128 or b >= 192 then break end
    i = i - 1
  end
  return s:sub(1, i)
end

-- Plain text: no colour codes, textures or atlases; nil for a secret value.
local function clean(text)
  text = DR.Plain(text)
  if text == nil then return nil end
  text = tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", "")
  local c = cut(text, K.TEXT_MAX)
  -- #173: a cut text never ends on an empty field (" · ", ", ")
  if #c < #text then c = (c:gsub("[%s,;]*\194\183[%s]*$", ""):gsub("[%s,;:]+$", "")) end
  return c
end
-- The text with its numbers blanked: "saves ~4 min" and "saves ~5 min" are the same advice.
local function shape(text) return ((text or ""):gsub("%d+", "#")) end

local function normTarget(t)
  if type(t) ~= "table" then return nil end
  local out = {}
  for _, k in ipairs({ "npc", "obj", "q", "item", "recipe", "map", "x", "y" }) do
    local v = tonumber(DR.Plain(t[k]))
    if v then out[k] = v end
  end
  return next(out) and out or nil
end
local function targetText(t)
  if not t then return nil end
  for _, k in ipairs({ "npc", "obj", "q", "item", "recipe" }) do
    if t[k] then return k .. ":" .. t[k] end
  end
  return nil
end

local advice = {}   -- key -> {kind, text, shape, t0, seen, tgt, closed = outcome}
DR.advice = advice
local adviceMin, adviceN = -1, 0

-- Refused advice (#91, #106): the tip row's X blocks an offer for the character (DingRushLog.refused[key]; DR.AdviceBlocked);
-- next (or a popup's No) puts it off for ADVICE_SKIP_SEC (session: DR.adviceSkip[key]). Unanswered, ignored, expired or
-- dismissed is no refusal. DR.AdviceRefused(key) is either; /dr advice lists the blocks, /dr advice reset clears both.
DR.ADVICE_SKIP_SEC = 600 -- tunable: how long "next" puts an offer off (s)
DR.adviceSkip = {}
local migrated = setmetatable({}, { __mode = "k" })

local function refusedTable(make)
  local log = type(DingRushLog) == "table" and DingRushLog or nil
  if not log then return nil end
  if type(log.refused) ~= "table" then
    if not make then return nil end
    log.refused = {}
  end
  local r = log.refused
  if not migrated[r] then
    migrated[r] = true
    for k, e in pairs(r) do if type(e) ~= "table" or e.x ~= true then r[k] = nil end end
  end
  return r
end

function DR.AdviceBlocked(key)
  local r = refusedTable(false)
  local e = r and key ~= nil and r[tostring(key)]
  return type(e) == "table" and e.x == true or false
end

function DR.AdviceSkipped(key)
  local u = key ~= nil and DR.adviceSkip[tostring(key)]
  if not u then return false end
  if GetTime() >= u then DR.adviceSkip[tostring(key)] = nil return false end
  return true
end

function DR.AdviceRefused(key)
  return DR.AdviceBlocked(key) or DR.AdviceSkipped(key)
end

-- The X: never offer this again (this character). Logged as rf,key,x,1.
function DR:AdviceBlock(key, kind)
  if key == nil then return end
  key = tostring(key)
  local r = refusedTable(true)
  if not r then return end
  local fresh = not (type(r[key]) == "table" and r[key].x)
  r[key] = { x = true, t = time and time() or 0, kind = kind and tostring(kind) or nil }
  DR.adviceSkip[key] = nil
  if fresh then Rec("rf", key, "x", 1) end
  DR.CapKeyed(r, K.REFUSE_MAX, "t")
  DR:AdviceDone(key, "x")
end

-- Next: put the offer off for ADVICE_SKIP_SEC. Not saved, not logged as a refusal (the ao record says "skipped").
function DR:AdviceSkip(key)
  if key == nil then return end
  key = tostring(key)
  DR.adviceSkip[key] = GetTime() + (tonumber(DR.ADVICE_SKIP_SEC) or 600)
  DR:AdviceDone(key, "skipped")
end

-- Forget every block and skip (or one key); returns how many were blocked. Logged.
function DR:AdviceReset(key)
  local r = refusedTable(false)
  local n = 0
  if r then
    for k, e in pairs(r) do
      if (key == nil or k == tostring(key)) then
        if type(e) == "table" and e.x == true then n = n + 1 end
        r[k] = nil
      end
    end
  end
  for k in pairs(DR.adviceSkip) do if key == nil or k == tostring(key) then DR.adviceSkip[k] = nil end end
  for k in pairs(DR.adviceIgn) do if key == nil or k == tostring(key) then DR.adviceIgn[k] = nil end end
  for k in pairs(DR.craftLineStore()) do if key == nil or k == tostring(key) then DR.craftLines[k] = nil end end
  Rec("rf", key ~= nil and tostring(key) or "", "reset", n)
  return n
end

-- #173: a profession row ignored ADVICE_QUIET_N times in one zone goes quiet there (DR.AdviceQuiet; the window folds
-- it into one quiet line) until it is followed, woken (DR.AdviceWake) or you change zone. An ignore: gone unfollowed
-- (sweep), or each ADVICE_QUIET_SEC shown unfollowed. Session memory: DR.adviceIgn[key] = {n, zone}.
DR.ADVICE_QUIET_N, DR.ADVICE_QUIET_SEC = 3, 300
DR.adviceIgn = {}
local QUIET_KINDS = { craft = true }
local function zoneNow() return DR.Pos and (DR.Pos()) or nil end
-- #1400, #1432: each craft line's showings: craftLines[key][meaning] = {t = last record (epoch), n = gone unfollowed}.
-- GAP: s between a line's records; TRIES: misses before it waits for its place; MAIL_SEC: s a closed mailbox counts;
-- KEEP: s a line's misses are kept (saved in DingRushLog, so over a /reload).
local CL = { GAP = 600, TRIES = 2, MAIL_SEC = 60, KEEP = 14400 }
local mail = { open = false }
DR.CRAFT_LINE, DR.craftLines, DR.craftMail = CL, {}, mail
DR:On("MAIL_SHOW", function() mail.open = true end)
DR:On("MAIL_CLOSED", function() if mail.open then mail.open, mail.closed = false, GetTime() end end)

local function epoch() return time and time() or GetTime() end
local function lines()
  local log = type(DingRushLog) == "table" and DingRushLog or nil
  if log then
    if type(log.craftLines) ~= "table" then log.craftLines = DR.craftLines or {} end
    DR.craftLines = log.craftLines
  end
  DR.craftLines = DR.craftLines or {}
  return DR.craftLines
end
DR.craftLineStore = lines

-- What the line asks for: a gathering row by its verb and nodes ("mine Copper", wherever it points: new nodes are a new
-- line), else its text without the numbers
local VERB = { skin = true, fish = true }
local function meaning(text)
  local verb = (text:match("^%s*(%a+)") or ""):lower()
  if verb == "mine" or verb == "pick" then return shape((text:gsub("%s*\194\183.*$", ""))) end
  if VERB[verb] then return verb end
  return shape(text)
end

-- true: at the place the line is acted on; false: not there; nil: it names no place (only the gap holds it)
local function atPlace(key, text)
  local low = text:lower()
  if low:find("^mail .- from ") then
    return mail.open or (mail.closed ~= nil and GetTime() - mail.closed <= CL.MAIL_SEC)
  end
  if low:find("^craft ") then
    return (IsResting and DR.Plain(IsResting()) and not (InCombatLockdown and InCombatLockdown())) and true or false
  end
  if low:find("^mine ") or low:find("^pick ") then -- a confirmed node of that profession
    local L = DR.Live
    return (L and L.NodeTarget and L:NodeTarget(key:match("^craft:(.+)$"))) and true or false
  end
  if low:find("^%s*fish here") then return true end
  return nil
end

-- A line's saved state; one older than KEEP is forgotten.
local function stateOf(key, m)
  local of = lines()[key]
  local st = of and of[m]
  if st and epoch() - st.t > CL.KEEP then of[m], st = nil, nil end
  return st
end

-- #1511: a line never asked for again is dropped at login.
DR:On("PLAYER_LOGIN", function()
  local all = lines()
  for key, of in pairs(all) do
    for m in pairs(of) do stateOf(key, m) end
    if not next(of) then all[key] = nil end
  end
end)

function DR.CraftLineHeld(key, text)
  key, text = tostring(key), clean(text) or ""
  local m = meaning(text)
  local st = stateOf(key, m)
  if not st then return false end
  local at = atPlace(key, text)
  if at then return false end -- never silenced where it can be done
  if st.n >= CL.TRIES and at == false then return true end
  local a = DR.advice[key]
  if a and a.shape == m then return false end -- still the same showing
  return epoch() - st.t < CL.GAP
end

-- A showing starts. True: the same line was recorded within GAP, so this one writes no new record.
local function craftLine(key, m)
  local st = stateOf(key, m)
  if st and epoch() - st.t < CL.GAP then return true end
  local all = lines()
  all[key] = all[key] or {}
  all[key][m] = { n = st and st.n or 0, t = epoch() }
  return false
end

-- Followed: the key's lines start over, but a craft or skill-up says nothing about a "mail from an alt" line.
local function followedLines(key)
  local of = lines()[key]
  if not of then return end
  for m in pairs(of) do if not m:lower():find("^mail .- from ") then of[m] = nil end end
  if not next(of) then lines()[key] = nil end
end

local function noteIgnore(key, kind, outcome)
  if outcome == "followed" then DR.adviceIgn[key] = nil return end
  if outcome ~= "ignored" or not QUIET_KINDS[kind] then return end
  local z, e = zoneNow(), DR.adviceIgn[key]
  if not e or e.zone ~= z then
    e = { n = 0, zone = z }
    DR.adviceIgn[key] = e
  end
  e.n = e.n + 1
end
function DR.AdviceQuiet(key)
  local e = key ~= nil and DR.adviceIgn[tostring(key)]
  if not e then return false end
  if e.zone ~= zoneNow() then DR.adviceIgn[tostring(key)] = nil return false end -- a new zone: offered again
  return e.n >= DR.ADVICE_QUIET_N
end
function DR.AdviceWake(key)
  if key == nil then return end
  DR.adviceIgn[tostring(key)], lines()[tostring(key)] = nil, nil
end

local function close(key, a, outcome, secs)
  if a.closed then return end
  a.closed = outcome
  if a.mute and outcome ~= "followed" then return end -- #1432: a re-show within GAP
  Rec("ao", key, outcome, floor((secs or (GetTime() - a.t0)) + 0.5))
  noteIgnore(key, a.kind, outcome)
  if a.kind == "craft" and (outcome == "ignored" or outcome == "expired") then
    local st = stateOf(key, a.shape)
    if st then st.n = st.n + 1 end
  end
end

function DR:Advice(kind, key, text, target)
  if not self.session or key == nil or kind == nil then return end
  key = tostring(key)
  if DR.AdviceRefused(key) then return end -- blocked (X) or put off (next): not offered
  if DR.AdviceQuiet(key) then return end -- #173: folded into the quiet line, not shown
  text = clean(text) or ""
  if kind == "craft" and DR.CraftLineHeld(key, text) then return end -- #1400: no new ad while held
  local now, sh = GetTime(), kind == "craft" and meaning(text) or shape(text)
  local a = advice[key]
  local tgt = normTarget(target)
  if a then
    a.seen = now
    if not a.closed and QUIET_KINDS[a.kind] and now - (a.tq or a.t0) >= DR.ADVICE_QUIET_SEC then
      a.tq = now
      noteIgnore(key, a.kind, "ignored")
    end
    if tgt then a.tgt = tgt end -- a moving target (hunt point) follows
    if a.shape == sh or a.closed then a.text = text; return end
    a.text, a.shape = text, sh
  else
    a = { kind = tostring(kind), text = text, shape = sh, t0 = now, seen = now, tgt = tgt }
    advice[key] = a
  end
  if a.kind == "craft" then
    a.mute = craftLine(key, sh)
    if a.mute then return end
  end
  local m = floor(now / 60)
  if m ~= adviceMin then adviceMin, adviceN = m, 0 end
  if adviceN >= K.ADVICE_PER_MIN then return end
  adviceN = adviceN + 1
  Rec("ad", a.kind, key, text, targetText(a.tgt), (routeStep()))
end

-- key: one advice; or an advice kind: every open advice of that kind.
function DR:AdviceDone(key, outcome)
  if not self.session or key == nil then return end
  key = tostring(key)
  local a = advice[key]
  if (outcome or "followed") == "followed" then -- #173: (also while quiet)
    DR.adviceIgn[key] = nil
    followedLines(key)
    if a and a.kind == "craft" and a.shape:lower():find("^mail .- from ") then return end -- #1432
  end
  if a then close(key, a, outcome or "followed") return end
  for k, b in pairs(advice) do
    if b.kind == key then close(k, b, outcome or "followed") end
  end
end

function DR:AdviceHit(field, value)
  if not self.session or value == nil then return end
  for k, a in pairs(advice) do
    if not a.closed and ((field == "kind" and a.kind == value) or (a.tgt and a.tgt[field] == value)) then
      close(k, a, "followed")
    end
  end
end

local function sweep(now)
  local N = DR.Nav
  for k, a in pairs(advice) do
    if now - a.seen > K.ADVICE_GONE then
      local shown = a.seen - a.t0
      close(k, a, (a.kind ~= "tip" and shown >= K.ADVICE_IGNORE) and "ignored" or "expired", shown)
      advice[k] = nil
    elseif not a.closed and a.tgt and a.tgt.map and a.tgt.x and a.tgt.y and N and N.Vector then
      local d = N.Vector(a.tgt.map, a.tgt.x, a.tgt.y)
      if d and d <= K.ADVICE_NEAR then close(k, a, "followed") end
    end
  end
end

function DR:RecUI(what, arg)
  if not self.session or what == nil then return end
  Rec("ui", what, arg ~= nil and clean(arg) or nil)
  local kind = UI_FOLLOWS[what]
  if what == "slash" and arg == "leave" then kind = "leave-offer" end
  if kind then self:AdviceHit("kind", kind) end
end

local ovSeen = {}
function DR:Override(kind, q, step)
  if not self.session or kind == nil then return end
  q = tonumber(DR.Plain(q))
  if q == 0 then q = nil end
  local key, now = tostring(kind) .. ":" .. tostring(q), GetTime()
  if ovSeen[key] and now - ovSeen[key] < K.OV_HOLD then return end
  ovSeen[key] = now
  Rec("ov", kind, q, step or (routeStep()))
  for k, a in pairs(advice) do
    if not a.closed and OVERRIDABLE[a.kind] then
      close(k, a, (q and a.tgt and a.tgt.q == q) and "followed" or "overridden")
    end
  end
end

-- ar on a change of source or title only (a hunt point moving every few kills is no change).
local arLast
local function arrowSource(t)
  if type(t) ~= "table" then return "none" end
  if t.live then
    if type(t.wkey) == "string" and t.wkey:find("^pick:") then return "here" end
    if type(t.wkey) == "string" and t.wkey:find("^prof:") then return "prof" end -- a profession row click (#51)
    if t.kind == "gather" or t.kind == "hunt" or t.kind == "ride" then return t.kind end -- #165: ride
    return "errand"
  end
  local R = DR.Router
  if R and R.lastSwitch and GetTime() - R.lastSwitch < K.ROUTER_RECENT then return "router" end
  return "route"
end
function DR:Arrow(target)
  if not self.session then return end
  local src = arrowSource(target)
  local title = type(target) == "table" and clean(target.title) or ""
  local sig = src .. "|" .. title
  if sig == arLast then return end
  arLast = sig
  local N, d = DR.Nav, nil
  if type(target) == "table" and N and N.Vector then d = N.Vector(target.map, target.x, target.y) end
  Rec("ar", src, title, d and floor(d + 0.5) or nil)
end

-- The navigator's offers (its state, read every 2 s), the router's and Live's tip lines.
local function errandOf(t, s)
  local wk = type(t.wkey) == "string" and t.wkey or ""
  local tgt = { map = t.map, x = t.x, y = t.y, q = t.q }
  if t.kind == "town" then
    tgt.npc = tonumber(wk:match("^town:(%d+)"))
    return "town", "town:" .. tostring(tgt.npc or t.title), tgt
  end
  if wk:find("^pick:") then return "here-pick", "pick:" .. tostring(t.q or wk), tgt end
  if t.kind == "hunt" then
    if s and (s.type == "COMPLETE" or s.type == "GRIND") and (t.q == nil or t.q == s.q) then return nil end -- the step's own hunt
    return "errand", "hunt:" .. tostring(t.q), tgt
  end
  if t.kind == "escort" and s and t.q == s.q then return nil end -- #136: the step's own escort
  return "errand", tostring(t.kind or "live") .. ":" .. (wk ~= "" and wk or tostring(t.title)), tgt
end

function DR:AdviceScan(Nav)
  if not self.session or type(Nav) ~= "table" then return end
  local now = GetTime()
  local s
  if Nav.Current then
    local ok, cur = pcall(Nav.Current, Nav)
    s = ok and type(cur) == "table" and cur or nil
  end
  local t = Nav.arrow
  if type(t) == "table" and t.live and t.kind ~= "ride" then -- #165: a ride is the way to the step, not advice
    local kind, key, tgt = errandOf(t, s)
    if kind then self:Advice(kind, key, t.head or t.title, tgt) end
  end
  -- the router's grind offer: an ad-hoc GRIND step to the gate level (Nav:GrindOffer)
  if s and s.adhoc and s.type == "GRIND" then
    local key = "grind:" .. tostring(s.level or "")
    self:Advice("grind-offer", key, s.note and ("Grind " .. tostring(s.note)) or "Grind", { map = s.map, x = s.x, y = s.y })
    local okI, inside = pcall(Nav.InsideArea, Nav, s)
    if okI and inside then self:AdviceDone(key, "followed") end
  end
  local h = Nav.hearthAdvice
  if type(h) == "table" and h.text then self:Advice("hearth", "hearth:" .. tostring(h.to or ""), h.text) end
  if type(Nav.hearthSoon) == "string" then self:Advice("hearth", "hearth-soon", Nav.hearthSoon) end
  if type(Nav.bindAdvice) == "string" then self:Advice("bind", "bind", Nav.bindAdvice) end
  if type(Nav.logoffAdvice) == "string" then self:Advice("logoff", "logoff", Nav.logoffAdvice) end
  local d = Nav.dropOffer
  if type(d) == "table" and type(d.ids) == "table" then
    -- #68: the waste-of-time offer has its own text; outcome: RecUI("drop") or the popup's "No"
    self:Advice("drop", "drop", type(d.tip) == "string" and d.tip or
      format("Quest log %s/%s: drop %d off-route quests", tostring(d.have), tostring(d.cap), #d.ids))
  end
  local m = Nav.atMailbox and not Nav.mailRun and Nav.mailOffer
  if type(m) == "table" then
    self:Advice("mail", "mail:" .. tostring(m.to),
      format("Mail %d items to %s", type(m.items) == "table" and #m.items or 0, tostring(m.to)))
  end
  local b = Nav.atMerchant and Nav.buyOffer
  if type(b) == "table" then self:Advice("buy", "buy:" .. tostring(b.name), format("Buy %s %s", tostring(b.count), tostring(b.name))) end
  local g = Nav.GearOffer and Nav:GearOffer()
  if type(g) == "table" then
    local id = tonumber(tostring(g.link or ""):match("item:(%d+)")) or tonumber(g.itemID)
    self:Advice("gear", "gear:" .. tostring(id or g.name), "Equip " .. tostring(g.name or g.link) ..
      (g.reason and (" (" .. tostring(g.reason) .. ")") or ""), id and { item = id } or nil)
  end
  for _, tip in ipairs(type(Nav.recentTips) == "table" and Nav.recentTips or {}) do
    if type(tip) == "table" and tip.t and now - tip.t < 20 then
      self:Advice("tip", "note:" .. cut(shape(clean(tip.text)), 40), tip.text)
    end
  end
  for _, line in ipairs(type(Nav.adjust) == "table" and Nav.adjust or {}) do
    if type(line) == "string" then self:Advice("tip", "adjust:" .. cut(shape(clean(line)), 40), line) end
  end
  local R = DR.RouterOn and DR.RouterOn()
  if R then
    local lo = R.leaveOffer
    if type(lo) == "string" and lo ~= "" then
      self:Advice("leave-offer", "leave:" .. tostring(s and s.q), lo, s and s.q and { q = s.q } or nil)
    end
    local ok, adv = pcall(R.Advice, R)
    for _, a in ipairs(ok and type(adv) == "table" and adv or {}) do
      if type(a) == "table" and a.text then
        self:Advice("leave-offer", tostring(a.kind or "router") .. ":" .. tostring(s and s.area), a.text)
      end
    end
  end
  local lines = Nav.LiveCall and Nav.LiveCall("GetLines")
  for _, l in ipairs(type(lines) == "table" and lines or {}) do
    local txt = type(l) == "table" and clean(l.text)
    -- objective lines (prio 70+) are the step itself; Equip/Mail lines are the offers above
    if txt and txt ~= "" and (tonumber(l.prio) or 0) < 69 and not txt:find("^Equip ") and not txt:find("^Mail ") then
      if l.kind == "town-later" then
        -- the town stop put off to a later route stop (#42): "Sell junk + repair in Darkshire (next stop)"
        local td = DR.Live and DR.Live.townDeferred
        local npc = type(td) == "table" and type(td.npc) == "table" and tonumber(td.npc.id) or nil
        self:Advice("defer-stop", "defer-stop:" .. tostring(npc or cut(shape(txt), 32)), txt, npc and { npc = npc } or nil)
      else
        self:Advice("tip", "live:" .. cut(shape(txt), 32), txt)
      end
    end
  end
  sweep(now)
  if self.RecoScan then self:RecoScan(Nav) end -- #163: the recommendation track (rn)
end

-- exports for the later parts
Recorder._.cut, Recorder._.clean, Recorder._.errandOf = cut, clean, errandOf
