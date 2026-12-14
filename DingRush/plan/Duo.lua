-- Plan, the duo (#188, #215; docs/DESIGN-V6.md 5.12a): two characters with one plan, each with its own log, XP and levels:
-- log sharing (addon messages), the partner's snapshot, the leader rule, the joint plan's prices and drop rule, the Plan
-- page's line and /dr duo. Off by default: with it off nothing here runs or changes a plan.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
DR = DR or {}

local Duo = {}
DR.Duo = Duo

local floor, max, min = math.floor, math.max, math.min
local format, tconcat, tsort = string.format, table.concat, table.sort
local ipairs, pairs, type, tonumber, tostring, pcall = ipairs, pairs, type, tonumber, tostring, pcall

Duo.K = {
  PREFIX = "DRDuo", V = 1,
  MSG_MAX = 250,      -- an addon message holds 255 bytes
  STALE_DAYS = 3,     -- a snapshot older than this plans solo
  PART_SEC = 60,      -- a set whose parts have not all come by then is dropped
  DONE_MAX = 300,     -- completed quests sent at most (those of your plan's stays ahead)
  SEND_SEC = 30,      -- one set every this many s at most
  LEAD_GAP = 1,       -- #215: the partner leads when this many levels below you; closer, the name that sorts first
  HEARD_SEC = 900,    -- #215: a partner heard this recently plays with you now (a group quest of 2 is in)
  RUN = 7,            -- yd/s on foot, x MOUNT from level 40 (Plan.Price's)
  MOUNT = 1.6,
}
local K = Duo.K
local OLD_PREFIX = "LP" .. "Duo" -- #764: a partner still on the old prefix is heard until the cut-off

local function wallNow() return time and time() or 0 end

---------------------------------------------------------------------------------------------------- the store
-- DingRushDB.duo = {v = 1, on (false), partner (Name-Realm), snap = {[Name-Realm] = {name, level, class, race,
--   faction, bid (s per XP; nil unknown), quests = {[q] = true}, done = {[q] = true}, plan (key), cur, t}}}
function Duo.DB()
  if type(DingRushDB) ~= "table" then return nil end
  local d = DingRushDB.duo
  if type(d) ~= "table" then d = { v = 1, on = false }; DingRushDB.duo = d end
  if type(d.snap) ~= "table" then d.snap = {} end
  return d
end
function Duo.On()
  local d = type(DingRushDB) == "table" and DingRushDB.duo
  return type(d) == "table" and d.on == true and type(d.partner) == "string" or false
end

-- The partner's snapshot when the duo is on and it is fresh: snap, nil; else nil, why ("off", "unheard", "stale").
function Duo.Partner(at)
  if not Duo.On() then return nil, "off" end
  local d = Duo.DB()
  local s = d.snap[d.partner]
  if type(s) ~= "table" then return nil, "unheard" end
  if (at or wallNow()) - (tonumber(s.t) or 0) > K.STALE_DAYS * 86400 then return nil, "stale" end
  return s
end

---------------------------------------------------------------------------------------------------- the leader
local function myName()
  local n = UnitName and UnitName("player")
  return tostring(DR.Plain and DR.Plain(n) or n or "")
end

-- #215: who leads: "me" or "partner" (and the partner's snapshot), nil when the duo is off or the partner unheard or
-- stale. The lower character leads; within LEAD_GAP levels the name that sorts first (both sides agree on it).
function Duo.Leader(at, level, name)
  local s = Duo.Partner(at)
  if not s then return nil end
  local a = tonumber(level) or (DR.Plan and DR.Plan.LevelNow and DR.Plan.LevelNow()) or 1
  local b = tonumber(s.level) or 1
  if b <= a - K.LEAD_GAP then return "partner", s end
  if a <= b - K.LEAD_GAP then return "me", s end
  return tostring(s.name or "") < tostring(name or myName()) and "partner" or "me", s
end

-- #215: the Atlas plan key to follow: the leader's (its head's), when the partner leads with an Atlas plan of your
-- faction; nil: your own plan.
function Duo.LeadKey(faction, at)
  local who, s = Duo.Leader(at)
  if who ~= "partner" then return nil end
  local key = s.plan and tostring(s.plan)
  if not (key and key:match("^%d+:%u+")) then return nil end
  if faction and s.faction and s.faction ~= faction then return nil end
  return key, s
end

-- #215: the leader's snapshot when plan p follows it (made from its key: p.duo) and it is on that plan now; nil else.
function Duo.Following(p, at)
  if type(p) ~= "table" or type(p.duo) ~= "table" then return nil end
  local s = Duo.Partner(at)
  if not (s and s.plan == p.key) then return nil end
  return s
end

-- #215: the partner in the plan's pricing context (PlanSearch.Retime's from.mate): {d (its level less yours, whole
-- levels), class}; nil when off, unheard or stale. Memoised on the snapshot and your level.
function Duo.Mate(level)
  local s = Duo.Partner()
  if not (s and tonumber(s.level)) then return nil end
  level = floor(tonumber(level) or (DR.Plan and DR.Plan.LevelNow and DR.Plan.LevelNow()) or 1)
  local m = Duo.mateMemo
  if m and m.t == s.t and m.L == level and m.lv == s.level then return m.mate end
  local mate = { d = floor(s.level) - level, class = s.class }
  Duo.mateMemo = { t = s.t, L = level, lv = s.level, mate = mate }
  return mate
end

-- #215: the partner has quest q in its log (as last heard; fresh).
function Duo.MateHas(q)
  local s = q and Duo.Partner()
  return s and type(s.quests) == "table" and s.quests[q] == true or false
end

-- #215: a group quest needing `need` is met by the duo: a party of 2, the partner heard within HEARD_SEC.
function Duo.GroupMet(need, at)
  if tonumber(need) ~= 2 then return false end
  local s = Duo.Partner(at)
  return s ~= nil and (at or wallNow()) - (tonumber(s.t) or 0) <= K.HEARD_SEC
end

---------------------------------------------------------------------------------------------------- the protocol
-- A set: one H line, then nQ quest-log lines and nD completed-quest lines, all with the same seq:
--   V|H|seq|level|CLASS|race|faction|bid ms per XP|nQ|nD|plan key|cur      V|Q|seq|i|id,id,...    V|D|seq|i|id,...
local function clean(s) return (tostring(s or ""):gsub("[|,]", "/")) end
local function chunks(ids, room)
  local out, cur, len = {}, {}, 0
  for _, q in ipairs(ids) do
    local w = tostring(q)
    if #cur > 0 and len + 1 + #w > room then out[#out + 1] = tconcat(cur, ","); cur, len = {}, 0 end
    cur[#cur + 1] = w
    len = len + (#cur > 1 and 1 or 0) + #w
  end
  if #cur > 0 then out[#out + 1] = tconcat(cur, ",") end
  return out
end

-- st = {level, class, race, faction, bid, quests = {ids}, done = {ids}, plan, cur} -> the set's messages.
function Duo.Encode(st, seq)
  local room = K.MSG_MAX - 24
  local q, d = chunks(st.quests or {}, room), chunks(st.done or {}, room)
  local bid = tonumber(st.bid) and floor(st.bid * 1000 + 0.5) or 0
  local out = { format("%d|H|%d|%.2f|%s|%s|%s|%d|%d|%d|%s|%d", K.V, seq, tonumber(st.level) or 1, clean(st.class),
    clean(st.race), clean(st.faction), bid, #q, #d, clean(st.plan), tonumber(st.cur) or 0) }
  for i, c in ipairs(q) do out[#out + 1] = format("%d|Q|%d|%d|%s", K.V, seq, i, c) end
  for i, c in ipairs(d) do out[#out + 1] = format("%d|D|%d|%d|%s", K.V, seq, i, c) end
  return out
end

local function split(s)
  local out = {}
  for f in (s .. "|"):gmatch("([^|]*)|") do out[#out + 1] = f end
  return out
end
local function idSet(t, s)
  for w in tostring(s or ""):gmatch("%d+") do t[tonumber(w)] = true end
end

-- One message from sender into the pending sets (Duo.pending). -> the finished snapshot when the set is whole.
Duo.pending = {}
function Duo.Decode(sender, msg, at)
  at = at or wallNow()
  local f = split(tostring(msg or ""))
  if tonumber(f[1]) ~= K.V then return nil end
  local seq, kind = tonumber(f[3]), f[2]
  if not seq then return nil end
  local p = Duo.pending[sender]
  if not p or p.seq ~= seq or at - p.t > K.PART_SEC then
    p = { seq = seq, t = at, q = {}, d = {}, nq = 0, nd = 0 }
    Duo.pending[sender] = p
  end
  if kind == "H" then
    p.h = { level = tonumber(f[4]), class = f[5], race = f[6], faction = f[7], bid = (tonumber(f[8]) or 0) > 0
      and tonumber(f[8]) / 1000 or nil, plan = f[11] ~= "" and f[11] or nil, cur = tonumber(f[12]) }
    p.wq, p.wd = tonumber(f[9]) or 0, tonumber(f[10]) or 0
  elseif (kind == "Q" or kind == "D") and tonumber(f[4]) then
    local part = kind == "Q" and p.q or p.d
    if not part[tonumber(f[4])] then
      part[tonumber(f[4])] = f[5] or ""
      if kind == "Q" then p.nq = p.nq + 1 else p.nd = p.nd + 1 end
    end
  else
    return nil
  end
  if not (p.h and p.nq >= p.wq and p.nd >= p.wd) then return nil end
  Duo.pending[sender] = nil
  local s = p.h
  s.name, s.t, s.quests, s.done = tostring(sender):gsub("%-.*$", ""), at, {}, {}
  for _, c in pairs(p.q) do idSet(s.quests, c) end
  for _, c in pairs(p.d) do idSet(s.done, c) end
  return s
end

-- CHAT_MSG_ADDON: a message of the partner's set; the snapshot is kept once its set is whole. -> true when kept.
function Duo.Receive(prefix, msg, channel, sender)
  local plain = DR.Plain or function(v) return v end
  prefix, msg, sender = plain(prefix), plain(msg), plain(sender) -- (payloads can be secret values in combat)
  if (prefix ~= K.PREFIX and prefix ~= OLD_PREFIX) or not Duo.On() then return false end
  local d = Duo.DB()
  local who = tostring(sender or "")
  if not who:find("-", 1, true) then who = who .. "-" .. tostring(d.partner:match("%-(.*)$") or "") end
  if who ~= d.partner then return false end -- only the partner you set: never a stranger in a group
  local s = Duo.Decode(who, msg)
  if not s then return false end
  d.snap[who] = s
  Duo.memo, Duo.mateMemo = nil, nil
  return true
end

-- Your side of the set, read from the client: level, class, race, faction, the plan's price of XP, the log, the
-- completed quests of the plan's stays ahead (DONE_MAX), the plan's key and stay.
function Duo.Mine()
  local Pl = DR.Plan
  local p = Pl and Pl.Get and Pl.Get()
  local st = { level = Pl and Pl.LevelNow and Pl.LevelNow() or 1, quests = DR.LogQuestIds and DR.LogQuestIds() or {},
    done = {} }
  if UnitClass then local _, c = UnitClass("player"); st.class = c end
  if UnitRace then local _, r = UnitRace("player"); st.race = r end
  if UnitFactionGroup then st.faction = UnitFactionGroup("player") end
  if type(p) == "table" then
    st.plan, st.cur = p.key, p.cur
    local e = type(p.eta) == "table" and type(p.eta.xp) == "table" and p.eta.xp
    st.bid = e and tonumber(e.bid) or nil
    local QL, seen = C_QuestLog, {}
    local isDone = QL and QL.IsQuestFlaggedCompleted
    for i = p.cur or 1, #p.stays do
      for _, q in ipairs(p.stays[i].handins or NO_LIST) do
        if #st.done >= K.DONE_MAX then break end
        if not seen[q] and isDone then
          seen[q] = true
          local ok, v = pcall(isDone, q)
          if ok and v then st.done[#st.done + 1] = q end
        end
      end
    end
  end
  return st
end

-- Sends your set to the party (not in combat, not in a raid, SEND_SEC apart). -> the messages sent, or nil.
Duo.seq, Duo.sentAt = 0, nil
function Duo.Send(force)
  if not Duo.On() then return nil end
  local CI = C_ChatInfo
  if not (CI and CI.SendAddonMessage) then return nil end
  if InCombatLockdown and InCombatLockdown() then Duo.queued = true return nil end
  if not (IsInGroup and IsInGroup()) or (IsInRaid and IsInRaid()) then return nil end
  local t = GetTime and GetTime() or 0
  if not force and Duo.sentAt and t - Duo.sentAt < K.SEND_SEC then Duo.queued = true return nil end
  Duo.seq, Duo.sentAt, Duo.queued = (Duo.seq % 9999) + 1, t, nil
  local msgs = Duo.Encode(Duo.Mine(), Duo.seq)
  for _, m in ipairs(msgs) do pcall(CI.SendAddonMessage, K.PREFIX, m, "PARTY") end
  return msgs
end

---------------------------------------------------------------------------------------------------- the joint plan
local function levelAfter(lv, xp)
  local XP = DR.Plan and DR.Plan.XP or {}
  while xp > 0 and lv < 60 do
    local L = floor(lv)
    local need = (L + 1 - lv) * (XP[L] or 1)
    if xp < need then return lv + xp / (XP[L] or 1) end
    xp, lv = xp - need, L + 1
  end
  return min(60, lv)
end
Duo.LevelAfter = levelAfter

-- A member's price of XP (s per XP): its plan's bid, else a grind on mobs of its level.
local function bidOf(m, L)
  if tonumber(m.bid) and m.bid > 0 then return m.bid end
  local s, _, x = DR.Model.Grind(L, L, false, m.class, 1)
  return (x and x > 0) and s / x or 0
end

-- Quest q's XP for member m at level L (opts.qxp, else Questie's base and level through Model.QuestXP; 0 unknown).
local function questXP(q, L, opts)
  if opts.qxp then return tonumber(opts.qxp(q, L)) or 0 end
  local QX = DR.Data and DR.Data.Questie and DR.Data.Questie("QuestXP")
  local e = QX and type(QX.db) == "table" and QX.db[q]
  if type(e) ~= "table" then return 0 end
  return DR.Model.QuestXP(tonumber(e[2]), tonumber(e[1]) or L, L)
end

-- Member m can hand in q: in its log, or not done and (opts.minLevel) of its level.
local function canTake(q, m, L, opts)
  if m.quests and m.quests[q] then return true end
  if m.done and m.done[q] then return false end
  local need = opts.minLevel and tonumber(opts.minLevel(q))
  return not need or L >= need
end

-- One stay priced for the pair at levels a (the plan's owner) and b: seconds, {xpA, xpB}, trivial kills.
local function stayFor(s, A, B, a, b, opts)
  local M, pr = DR.Model, type(s.price) == "table" and s.price or {}
  local La, Lb = floor(a), floor(b)
  local lo = min(La, Lb)
  local T = (tonumber(pr.yd) or 0) / (lo >= 40 and K.RUN * K.MOUNT or K.RUN) + (tonumber(pr.fix) or 0)
  local xa, xb, triv = 0, 0, 0
  local dg = s.dungeon ~= nil
  local mA, mB = { { level = Lb, class = B.class } }, { { level = La, class = A.class } }
  local function kills(ml, el, n)
    local sa, _, pa, ta = M.MixedKill(La, ml, el, A.class, mA, M.K.WALK, dg)
    local sb, _, pb = M.MixedKill(Lb, ml, el, B.class, mB, M.K.WALK, dg)
    -- the lower member's seconds: a trivial kill is its solo kill, never the higher one's help
    T = T + n * (La <= Lb and sa or sb)
    xa, xb = xa + n * pa, xb + n * pb
    if ta then triv = triv + n end
  end
  for _, k in ipairs(pr.kills or NO_LIST) do kills(tonumber(k[2]) or lo, k[3] and true or false, tonumber(k[4]) or 0) end
  for _, g in ipairs(s.grinds or NO_LIST) do
    -- the grind's target is the plan owner's level; its kills pay both
    local ml, el = tonumber(g.ml) or La, g.elite and true or false
    local _, _, x1 = M.MixedKill(La, ml, el, A.class, mA, M.K.WALK, dg)
    local need = DR.Plan.XPBetween(max(a, tonumber(g.from) or a), DR.Plan.Target(g))
    if x1 and x1 > 0 and need > 0 then kills(ml, el, need / x1) end
  end
  for _, q in ipairs(s.handins or NO_LIST) do
    if canTake(q, A, La, opts) then xa = xa + questXP(q, La, opts) end
    if canTake(q, B, Lb, opts) then xb = xb + questXP(q, Lb, opts) end
  end
  return T, xa, xb, triv
end

-- The joint plan: the plan's stays from `from` (1) walked by both, each with its own XP and level. A = you, B = the partner
-- ({level, class, quests, done, bid}); opts = {qxp(q, L), minLevel(q)}. A stay is dropped when it costs one member under
-- 60 more seconds than its XP is worth to them. Pure. -> {stays = {{i, sec, xp = {a, b}, at = {a, b}, trivial}}, dropped, levels, sec}
function Duo.Plan(stays, A, B, opts, from)
  opts = opts or {}
  local a, b = tonumber(A.level) or 1, tonumber(B.level) or 1
  local out = { stays = {}, dropped = {}, sec = 0 }
  for i = from or 1, #(stays or {}) do
    local s = stays[i]
    local T, xa, xb, triv = stayFor(s, A, B, a, b, opts)
    local wa = a < 60 and xa * bidOf(A, floor(a)) or nil
    local wb = b < 60 and xb * bidOf(B, floor(b)) or nil
    -- (named: the member it costs the most seconds over its worth)
    local la, lb, who = wa and T - wa, wb and T - wb, nil
    if la and la > 0 then who = 1 end
    if lb and lb > 0 and (not who or lb > la) then who = 2 end
    if who then
      out.dropped[#out.dropped + 1] = { i = i, who = who, sec = floor(T + 0.5), worth = floor((who == 1 and wa or wb) + 0.5) }
    else
      out.stays[#out.stays + 1] = { i = i, sec = floor(T + 0.5), xp = { floor(xa + 0.5), floor(xb + 0.5) }, at = { a, b },
        trivial = triv > 0 and floor(triv + 0.5) or nil }
      a, b = levelAfter(a, xa), levelAfter(b, xb)
      out.sec = out.sec + T
    end
  end
  out.levels, out.sec = { a, b }, floor(out.sec + 0.5)
  return out
end

-- The joint plan of your plan record with the partner's snapshot (memoised by stay, level and snapshot). nil: off.
function Duo.Joint(p, at)
  local s = Duo.Partner(at)
  if not (s and type(p) == "table" and type(p.stays) == "table") then return nil end
  local me = Duo.Mine()
  local key = tostring(p.made) .. ":" .. tostring(p.cur) .. ":" .. floor((me.level or 1) * 20) .. ":" .. tostring(s.t)
  if Duo.memo and Duo.memo.key == key then return Duo.memo.jp end
  local mine = {}
  for _, q in ipairs(me.quests) do mine[q] = true end
  local jp = Duo.Plan(p.stays, { level = me.level, class = me.class, quests = mine, bid = me.bid }, s, nil, p.cur or 1)
  Duo.memo = { key = key, jp = jp }
  return jp
end

---------------------------------------------------------------------------------------------------- the words
-- The Plan page's one line on whom the plan is for; nil when the duo is off.
function Duo.Line(p, at)
  if not Duo.On() then return nil end
  local d = Duo.DB()
  local name = tostring(d.partner):gsub("%-.*$", "")
  local s, why = Duo.Partner(at)
  if not s then
    if why == "stale" then
      local age = DR.Account and DR.Account.AgeText and DR.Account.AgeText(d.snap[d.partner].t, at) or "long ago"
      return format("Plan for you alone: %s was last heard %s", name, age)
    end
    return format("Plan for you alone: no word from %s yet (group up with DingRush on both)", name)
  end
  local jp = Duo.Joint(p, at)
  local same = s.plan and type(p) == "table" and s.plan == p.key and " (the same plan)" or ""
  local who = Duo.Leader(at)
  local lead = who == "partner" and format("; %s leads", name) or (who == "me" and "; you lead" or "")
  if not jp then return format("Plan for you and %s (level %d)%s%s", name, floor(s.level or 1), same, lead) end
  return format("Plan for you and %s (level %d)%s: %d stays together, %d dropped%s", name, floor(s.level or 1), same,
    #jp.stays, #jp.dropped, lead)
end

---------------------------------------------------------------------------------------------------- live
local function hook()
  if Duo.hooked or not (DR.On and C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) then return end
  Duo.hooked = true
  pcall(C_ChatInfo.RegisterAddonMessagePrefix, K.PREFIX)
  pcall(C_ChatInfo.RegisterAddonMessagePrefix, OLD_PREFIX)
  DR:On("CHAT_MSG_ADDON", function(_, prefix, msg, channel, sender) Duo.Receive(prefix, msg, channel, sender) end)
  local function send() if Duo.On() then Duo.Send() end end
  for _, ev in ipairs({ "GROUP_ROSTER_UPDATE", "PLAYER_LEVEL_UP", "QUEST_ACCEPTED", "QUEST_TURNED_IN" }) do DR:On(ev, send) end
  DR:On("PLAYER_REGEN_ENABLED", function() if Duo.queued and Duo.On() then Duo.Send() end end)
  -- #215: a new stay is news for the partner (its plan's stay in the head)
  local Pl = DR.Plan
  if Pl and Pl.OnStay then Pl.OnStay(function(_, _, _, quiet) if not quiet then send() end end) end
end
Duo.Hook = hook

-- /dr duo [<name> | on | off]: the partner, the switch, the status.
function Duo.Command(rest)
  local d = Duo.DB()
  if not d then return end
  local w = tostring(rest or ""):match("^%s*(%S*)") or ""
  local say = DR.Print or print
  if w:lower() == "off" then
    d.on = false
  elseif w:lower() == "on" then
    if not d.partner then say("duo: name your partner first: /dr duo <name>") return end
    d.on = true
  elseif w ~= "" then
    local realm = GetNormalizedRealmName and GetNormalizedRealmName() or (GetRealmName and GetRealmName()) or ""
    d.partner, d.on = w:find("-", 1, true) and w or (w .. "-" .. tostring(realm):gsub("%s", "")), true
  end
  Duo.memo, Duo.mateMemo = nil, nil
  if d.on then hook(); Duo.Send(true) end
  local Pl = DR.Plan
  say("duo: " .. (Duo.Line(Pl and Pl.Get and Pl.Get()) or "off (/dr duo <name> to plan with a partner)"))
end

if type(DR.commands) == "table" then
  DR.commands.duo = function(rest) Duo.Command(rest) end
  if type(DR.COMMAND_HELP) == "table" then
    DR.COMMAND_HELP.duo = "[<name> | on | off] - plan with a partner: one plan for two logs (off by default)"
  end
end
if DR.On then DR:On("PLAYER_LOGIN", function() if Duo.On() then hook() end end) end
