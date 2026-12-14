-- Recorder, part 3/5 (#153): the recommendation track (rn records) and the hourly audit (au records, #163).
local _, DR = ...
local Recorder = DR.Recorder
local tonumber, GetTime = tonumber, GetTime
local format, floor = string.format, math.floor
-- #153: the earlier parts' locals (Recorder._)
local Rec, cut, clean, errandOf = Recorder._.Rec, Recorder._.cut, Recorder._.clean, Recorder._.errandOf
-- The recommendation track (rn: a change of NOW or NEXT, every 2 s at most RN_PER_MIN a minute) and the hourly audit (au:
-- every 60 min of active play and /dr audit). Fields and rules: docs/RECORDS.md and tools/audit.py.
do
  local K = Recorder.K
  K.RN_PER_MIN = 12 -- rn records a minute at most
  K.NEXT_STABLE = 6 -- s a NEXT-only change must hold before it is written
  K.KEY_MAX = 24 -- bytes of a step key
  K.WHY_MAX = 40 -- bytes of a replan reason
  K.RECENT = 10 -- s: a decision or navigator move this recent is the reason
  K.AUDIT_EVERY = 3600 -- active s between hourly audits
  K.HOURS_KEEP = 48 -- compact hourly summaries kept in DingRushLog.audit.hours
  K.PACE_KEEP = 5 * 3600 -- active s of following the fallback plan rate remembers (then halved)
  K.NOISE_SEC = 120
  K.NOISE_FRAC = 0.25
  K.MIN_EPISODE = 60
  K.EP_GAP = 600
  K.KILL_LINK = 15
  K.SIDE_SEC = 60
  K.GRACE = 3
  K.FOLLOW_SHORT = 20
  K.IDLE_GAP = 120
  K.VISIT_LINK = 300 -- new #110: a window (AH, bank, craft) this soon before a quest's progress is that quest's
  K.TALK_SEC = 15
  K.HANDIN_SEC = 20
  local TYPE_CODE = { ACCEPT = "A", COMPLETE = "C", TURNIN = "T", GRIND = "G", RUN = "R", FLY = "F", HEARTH = "H",
    BIND = "B", TRAIN = "TR", DUNGEON = "D", GETFP = "FP", BUY = "BY", SELL = "SE", BUFF = "BF", COOK = "CK",
    LOGOFF = "LO", NOTE = "N", MAIL = "M", AH = "AH" }
  local A = {}              -- the module (DR.Audit), for /dr audit and the tests
  DR.Audit = A
  -- these four read the live K, so a /dr k set shows (the tests and /dr audit read them from A)
  local MIRROR = { NOISE_SEC = true, NOISE_FRAC = true, MIN_EPISODE = true, AUDIT_EVERY = true }
  setmetatable(A, { __index = function(_, k) if MIRROR[k] then return K[k] end end })

  local function stepKey(s)
    if type(s) ~= "table" then return "-" end
    local t = tostring(s.type or "?")
    local code = TYPE_CODE[t:upper()] or t:sub(1, 3):lower()
    local q = tonumber(s.q)
    if (code == "A" or code == "C" or code == "T") and q then return code .. floor(q) end
    if code == "G" and tonumber(s.untilLevel) then return "G" .. floor(tonumber(s.untilLevel)) end
    if code == "D" and tonumber(s.area) then return "D" .. floor(tonumber(s.area)) end
    return code
  end
  A.StepKey = stepKey
  local function questOf(key)
    key = tostring(key or "")
    return tonumber(key:match("^[ACT](%d+)$") or key:match("^E:hunt:(%d+)$") or key:match("^E:pick:(%d+)$"))
  end
  local function keyCode(key)
    key = tostring(key or "")
    if key:sub(1, 2) == "E:" then return "E:" .. (key:sub(3):match("^([^:]*)") or "") end
    return key:match("^(%a+)") or key
  end
  A.QuestOf, A.KeyCode = questOf, keyCode

  -- Predicted seconds and XP of a step (the planner's minutes and XP, the live plan's, the router's talk times).
  local function stepSec(s)
    local m = tonumber(s and s.minutes)
    if m then return floor(m * 60 + 0.5) end
    if s and s.type == "ACCEPT" then return K.TALK_SEC end
    if s and s.type == "TURNIN" then return K.HANDIN_SEC end
    return nil
  end
  local function stepXP(s, route)
    if type(s) ~= "table" then return nil end
    local x = tonumber(s.xp) or tonumber(s.killXP)
    if not x and s.type == "TURNIN" and s.q and type(route) == "table" and type(route.quests) == "table" then
      local qi = route.quests[s.q]
      x = type(qi) == "table" and tonumber(qi.xp) or nil
    end
    return x and floor(x + 0.5) or nil
  end

  -- NOW (the step, or the errand the window shows as NOW) and the 2nd-4th steps, as the NOW and NEXT cards have them.
  local function nowNext(Nav)
    local n = DingRushLog and DingRushLog.nav
    if not (n and Nav.route) then return nil end
    local s = Nav:Current()
    local errand
    local t = Nav.arrow
    if type(t) == "table" and t.live and t.kind == "ride" and type(t.ride) == "table" then
      -- #165: the ride the way to the step starts with is NOW (in the air too), the step 2nd
      errand = tostring(t.ride.code or "F")
    elseif type(t) == "table" and t.live and t.map and t.x and t.y then
      local kind, key = errandOf(t, s)
      if kind then errand = "E:" .. cut(tostring(key), K.KEY_MAX - 2) end
    end
    local list = {}
    if errand and s then list[1] = s end
    local j = n.step
    while #list < 3 do
      local ns, nj
      if Nav.NextOpen then ns, nj = Nav:NextOpen(j) else nj = j + 1; ns = Nav.steps[nj] end
      if not ns then break end
      list[#list + 1] = ns
      j = nj
    end
    return errand or (s and cut(stepKey(s), K.KEY_MAX)) or "-", list, s, errand
  end

  local last = {}           -- the last written rn: now, sig, route, made, errand, ep
  local pend                -- a NEXT-only change waiting: {sig, t}
  local rnMin, rnN = -1, 0

  local function reason(Nav, now, errand)
    local r = Nav.route
    local Rp = DR.Replan
    if last.sig == nil then return "login" end
    if r ~= last.route or (r and r.made ~= last.made) then
      if r and r.source ~= "live" and last.route and last.route.source == "live" then return "seed" end
      local L = Rp and Rp.LiveState and Rp:LiveState()
      local why = type(L) == "table" and type(L.req) == "table" and L.req.why or nil
      return "replan:" .. cut((tostring(clean(why) or "new route"):gsub("%s+", " ")), K.WHY_MAX)
    end
    local ep = time()
    local R = DR.Router
    local d = R and R.decisions and R.decisions[#R.decisions]
    if type(d) == "table" and tonumber(d.t) and ep - d.t <= K.RECENT and d.t >= (last.ep or 0) then
      return tostring(d.kind)
    end
    local n = DingRushLog and DingRushLog.nav
    local h = n and type(n.history) == "table" and n.history[#n.history]
    if type(h) == "table" and tonumber(h[1]) and ep - h[1] <= K.RECENT and h[1] >= (last.ep or 0) and h[4] then
      return tostring(h[4])
    end
    if errand and not last.errand then return "errand" end
    if last.errand and not errand then return "errand-end" end
    if now == last.now then return "next" end
    return "step"
  end

  function DR:RecoScan(Nav)
    if not self.session or type(Nav) ~= "table" then return end
    local ok, now, list, s, errand = pcall(nowNext, Nav)
    if not ok or not now then return end
    -- #265: NOW and its priced seconds to the objectives' feeder (Plan.Kinds: a NOW step done is played against them)
    if DR.PlanKinds and DR.PlanKinds.StepNow then DR.PlanKinds.StepNow(now, (not errand) and s and stepSec(s) or nil) end
    local parts, keys = {}, {}
    for i, st in ipairs(list) do
      local k = cut(stepKey(st), K.KEY_MAX)
      keys[i] = k
      local sec = stepSec(st)
      parts[i] = sec and (k .. ":" .. sec) or k
    end
    local nextField = table.concat(parts, ";")
    local sig = now .. "|" .. table.concat(keys, ";")
    local gt = GetTime()
    if sig == last.sig then pend = nil return end
    if last.sig ~= nil and now == last.now and Nav.route == last.route then -- NEXT only: it must hold a moment
      if not pend or pend.sig ~= sig then pend = { sig = sig, t = gt } return end
      if gt - pend.t < K.NEXT_STABLE then return end
    end
    local m = floor(gt / 60)
    if m ~= rnMin then rnMin, rnN = m, 0 end
    if rnN >= K.RN_PER_MIN then return end
    rnN = rnN + 1
    local why = reason(Nav, now, errand)
    local r = Nav.route
    local src = (r and r.source == "live" and "live") or (r and "seed") or "none"
    local cur = (not errand) and s or nil
    local lvlSec, xpLeft, altName, altSec
    if not DR.Plain(UnitAffectingCombat("player")) then
      local Rp = DR.Replan
      if Rp and Rp.ToLevel then
        local okT, t = pcall(Rp.ToLevel, Rp)
        if okT and tonumber(t) then lvlSec = floor(t + 0.5) end
      end
      if Rp and Rp.Alt then
        local okA, a = pcall(Rp.Alt, Rp)
        if okA and type(a) == "table" and tonumber(a.tAlt) and tonumber(a.tMain) then
          altName, altSec = cut(clean(a.name) or "alt", K.KEY_MAX), floor(a.tAlt - a.tMain + 0.5)
        end
      end
    end
    local xp, mx = DR.Num(UnitXP, "player"), DR.Num(UnitXPMax, "player")
    if xp and mx and mx > 0 then xpLeft = math.max(0, mx - xp) end
    Rec("rn", now, nextField, why, src, cur and stepSec(cur) or nil, cur and stepXP(cur, r) or nil, lvlSec, xpLeft,
      altName, altSec)
    last = { now = now, sig = sig, route = r, made = r and r.made, errand = errand, ep = time() }
    pend = nil
  end

  ---------------------------------------------------------------------------
  -- The audit: the two tracks of [from, to] lined up (tools/audit.py's rules)
  ---------------------------------------------------------------------------
  local NEED = { rn = 1, qa = 1, qe = 1, xq = 1, qp = 1, qc = 1, qt = 1, qx = 1, k = 1, xo = 1, hs = 1, fs = 1, fe = 1, hb = 1, v = 1,
    cr = 1, dd = 1, p = 1, c1 = 1, lt = 1, tp = 1, nd = 1, ar = 1, ["in"] = 1, out = 1, s = 1, ao = 1 } -- new #110: in / out = the instance, s = a session's start
  local ACTIVE = { k = 1, qa = 1, qt = 1, qp = 1, qc = 1, c1 = 1, lt = 1, fs = 1, fe = 1, hs = 1, v = 1 }
  local function split(r)
    local t = {}
    for part in (r .. ","):gmatch("(.-),") do t[#t + 1] = part end
    return t
  end
  local function nf(v) return tonumber(v) end

  -- {abs t, fields, seq} of the saved sessions in [from, to] (and the recommendations before from), oldest first.
  function A.Collect(from, to)
    local out, seq = {}, 0
    local list = DingRushLog and DingRushLog.sessions or {}
    for _, s in ipairs(list) do
      local st = tonumber(s.start)
      local recs = type(s.recs) == "table" and s.recs or nil
      if st and recs and st <= to then
        local n = #recs
        local lastT = n > 0 and tonumber(tostring(recs[n]):match("^[^,]*,([^,]*)")) or 0
        if st + (lastT or 0) >= from - 2 * K.AUDIT_EVERY then
          for i = 1, n do
            local r = tostring(recs[i])
            local k, t = r:match("^([^,]*),([^,]*)")
            if NEED[k] then
              local abs = st + (tonumber(t) or 0)
              if abs <= to and (abs >= from or k == "rn" or k == "in" or k == "out" or k == "s") then
                seq = seq + 1
                out[#out + 1] = { abs, split(r), seq }
              end
            end
          end
        end
      end
    end
    table.sort(out, function(x, y) if x[1] ~= y[1] then return x[1] < y[1] end return x[3] < y[3] end)
    return out
  end

  -- Active seconds in [a, b]: activity records at most IDLE_GAP s apart, not while /afk.
  local function activeFn(recs)
    local times, afk = {}, {}
    local lastP
    for _, e in ipairs(recs) do
      local f = e[2]
      if ACTIVE[f[1]] or (f[1] == "p" and f[6] ~= "0") then times[#times + 1] = e[1] end
      if f[1] == "p" then
        if lastP and lastP.afk then afk[#afk + 1] = { lastP.t, e[1] } end
        lastP = { t = e[1], afk = f[7] == "1" }
      end
    end
    local function inAfk(t)
      for _, s in ipairs(afk) do if t >= s[1] and t < s[2] then return true end end
      return false
    end
    return function(a, b)
      local sum = 0
      for i = 1, #times - 1 do
        local x, y = times[i], times[i + 1]
        if y > a and x < b and y - x > 0 and y - x <= K.IDLE_GAP and not inAfk(x) then
          sum = sum + math.max(0, math.min(y, b) - math.max(x, a))
        end
      end
      return sum
    end
  end

  local function relation(a, now, nxt)
    local q = a.q
    local nq, code = questOf(now), keyCode(now)
    if q and a.kind ~= "qx" and not (a.kind == "k" and a.filler) then
      if nq == q then return "on" end
      for _, k in ipairs(nxt) do if questOf(k) == q then return "next" end end
      return "off"
    end
    local key = a.key
    if key == "K" then
      -- new #110 (tools/audit.py): a kill inside an instance is the plan's only under a dungeon NOW
      if a.inside then return code == "D" and "on" or "off" end
      return (code == "G" or code == "E:hunt") and "on" or "filler"
    end
    if key == "V" then
      -- new #115: under the plan's AH stop the AH, the bank and the town's errands folded there are the plan's; an AH
      -- visit with the AH stop among NEXT is "next"
      if code == "AH" then return "on" end
      -- new #110: the AH and the bank are off unless NOW asks for them (NOW's quest progresses after the window: a
      -- craft step's chain, Craft); a vendor or a mailbox is play
      if a.visit == "ah" or a.visit == "bank" then
        if nq and a.lq == nq then return "on" end
        if a.visit == "ah" then for _, k in ipairs(nxt) do if keyCode(k) == "AH" then return "next" end end end
        return "off"
      end
      return code == "E:town" and "on" or "filler"
    end
    if key == "CR" then return (code == "E:prof" or (nq and a.lq == nq)) and "on" or "off" end
    if key == "H" or key == "F" or key == "B" or key == "TR" then
      if code == key then return "on" end
      for _, k in ipairs(nxt) do if keyCode(k) == key then return "next" end end
      return (key == "H" or key == "F") and "off" or "filler"
    end
    return "filler"
  end
  A.Relation = relation -- (the tests)

  -- (label, delta s, noise s): player-mistake, router-wrong or neutral (tools/audit.py verdict).
  function A.Verdict(T, xp, lam, reorderPred)
    T = T or 0
    local noise = math.max(K.NOISE_SEC, K.NOISE_FRAC * math.max(0, T))
    if T < K.MIN_EPISODE then return "neutral", 0, noise end
    local delta
    if reorderPred then delta = T - reorderPred
    elseif lam and lam > 0 then delta = T - (xp or 0) / lam
    else return "neutral", 0, noise end
    if delta > noise then return "player-mistake", delta, noise end
    if delta < -noise then return "router-wrong", delta, noise end
    return "neutral", delta, noise
  end

  -- The tracks from the collected records.
  local function tracks(recs, from)
    local rtrack, acts, ctx, aos = {}, {}, {}, {}
    local progress = {}
    for _, e in ipairs(recs) do
      local f = e[2]
      if (f[1] == "qp" or f[1] == "qc") and e[1] >= from then
        -- new #115: the extra and on-path marks ride on the quest's progress records (qp f[10..11], qc f[7..8])
        local i0 = f[1] == "qp" and 10 or 7
        progress[#progress + 1] = { e[1], nf(f[3]), f[i0] == "1", f[i0 + 1] }
      end
    end
    local pi = 1
    -- new #110: the quest whose progress comes next after t, within VISIT_LINK s
    local function linked(t)
      for _, pr in ipairs(progress) do
        if pr[1] > t then return pr[1] - t <= K.VISIT_LINK and pr[2] or nil end
      end
      return nil
    end
    local inside = false -- new #110: in an instance (in .. out)
    for _, e in ipairs(recs) do
      local t, f = e[1], e[2]
      local k = f[1]
      if k == "in" then inside = true elseif k == "out" or k == "s" then inside = false end -- (s: a new session)
      if k == "rn" then
        local nxt, secs = {}, {}
        for part in tostring(f[4] or ""):gmatch("[^;]+") do
          local key, sec = part, nil
          if part:sub(1, 2) ~= "E:" then key, sec = part:match("^([^:]*):?(.*)$") end
          nxt[#nxt + 1] = key
          secs[key] = tonumber(sec)
        end
        local prev = rtrack[#rtrack]
        local lvl, left = nf(f[9]), nf(f[10])
        if not lvl and prev and prev.lvlSec then lvl, left = prev.lvlSec, left or prev.xpLeft end -- in combat: the last
        rtrack[#rtrack + 1] = { t = t, now = f[3] or "-", next = nxt, secs = secs, why = f[5], nowSec = nf(f[7]),
          nowXP = nf(f[8]), lvlSec = lvl, xpLeft = left }
      elseif t >= from then
        local a
        if k == "qa" or k == "qp" or k == "qc" or k == "qt" then
          local code = (k == "qa" and "A") or (k == "qt" and "T") or "C"
          local q = nf(f[3])
          a = { key = code .. tostring(q), q = q, kind = k, xp = k == "qt" and (nf(f[4]) or 0) or 0,
            xk = k == "qt" and "quest" or nil }
          -- extra (taken by habit, in no stay) and on-path marks; a qa or qt is an extra when a qe record of its quest
          -- follows (below)
          if k == "qp" or k == "qc" then
            local i0 = k == "qp" and 10 or 7
            a.extra = f[i0] == "1" or nil
            a.onpath = f[i0 + 1]
          end
        elseif k == "qe" then
          local q = nf(f[3])
          for j = #acts, 1, -1 do
            local p = acts[j]
            if p.t < t - 5 then break end
            if p.kind == (f[4] == "t" and "qt" or "qa") and p.q == q then
              p.extra = true
              if f[4] == "t" then p.onpath = f[5] end
              break
            end
          end
        elseif k == "qx" then
          a = { key = "X", kind = k, xp = 0, q = nf(f[3]) }
        elseif k == "k" then
          while progress[pi] and progress[pi][1] < t do pi = pi + 1 end
          local pr = progress[pi] and progress[pi][1] - t <= K.KILL_LINK and progress[pi] or nil
          local q = pr and pr[2] or nil
          a = { key = q and ("C" .. q) or "K", q = q, kind = k, xp = nf(f[4]) or 0, xk = "kill", filler = q == nil,
            inside = inside }
          if pr then a.extra, a.onpath = pr[3] or nil, pr[4] end
        elseif k == "xo" then a = { key = "K", kind = k, xp = nf(f[3]) or 0, xk = "other", filler = true }
        elseif k == "hs" then a = { key = "H", kind = k, xp = 0 }
        elseif k == "fs" then a = { key = "F", kind = k, xp = 0 }
        elseif k == "hb" then a = { key = "B", kind = k, xp = 0 }
        elseif k == "v" and f[3] == "trainer" then a = { key = "TR", kind = k, xp = 0 }
        elseif k == "v" and (f[3] == "merchant" or f[3] == "mail" or f[3] == "ah" or f[3] == "bank") then
          a = { key = "V", kind = k, xp = 0, filler = true, visit = f[3], lq = linked(t) }
        elseif k == "cr" then a = { key = "CR", kind = k, xp = 0, filler = true, lq = linked(t) }
        elseif k == "dd" then
          a = { key = "D", kind = k, xp = 0, filler = true }
          ctx[#ctx + 1] = { t = t, death = true }
        elseif k == "tp" then
          local free, tapped, players = nf(f[3]) or 0, nf(f[4]) or 0, nf(f[5]) or 0
          ctx[#ctx + 1] = { t = t, tapped = (free + tapped) > 0 and tapped / (free + tapped) or 0, players = players }
        elseif k == "nd" then
          local why = tostring(f[6] or ""):lower()
          ctx[#ctx + 1] = { t = t, contested = f[3] == "contested" or why:find("contested", 1, true) ~= nil,
            gate = f[3] == "gate" or f[3] == "death" or (f[3] == "defer" and why:find("level", 1, true) ~= nil) }
        elseif k == "ar" then
          ctx[#ctx + 1] = { t = t, dist = nf(f[5]) }
        elseif k == "ao" then
          aos[#aos + 1] = { t = t, key = tostring(f[3] or ""), out = f[4] } -- #165: errand NOWs' outcomes
        end
        if a then a.t = t; acts[#acts + 1] = a end
      end
    end
    return rtrack, acts, ctx, aos
  end

  local function causeOf(ep, ctx)
    local c = { tapped = 0, players = 0 }
    for _, x in ipairs(ctx) do
      if x.t >= ep.a - 1 and x.t <= ep.b + 1 then
        if x.tapped and x.tapped > c.tapped then c.tapped = x.tapped end
        if x.players and x.players > c.players then c.players = x.players end
        if x.contested then c.contested = true end
        if x.gate or x.death then c.gate = true end
        if x.dist and not c.dist then c.dist = x.dist end
      end
    end
    if c.contested or c.tapped >= 0.5 or c.players >= 2 then return "contested" end
    if c.gate then return "gates" end
    if ep.kind == "reordered" or (c.dist or 0) >= 800 then return "travel" end
    if ep.xp > 0 and ep.xpQuest >= 0.5 * ep.xp then return "quest value" end
    if ep.xp > 0 and ep.xpKill >= 0.5 * ep.xp then return "kill speed" end
    return "other"
  end

  -- #165: a NOW nothing worked on that needed doing: a hearth, bind or train step, or an errand whose advice closed
  -- unfollowed. Plain play under it (kills, loot) made it look followed.
  local ACT_CODES = { H = true, B = true, TR = true }
  local NOT_DONE = { ignored = true, dismissed = true, x = true, skipped = true, overridden = true }
  local function ignoredNow(s, aos)
    local now = tostring(s.now or "")
    if ACT_CODES[keyCode(now)] then return true end
    if now:sub(1, 2) ~= "E:" then return false end
    local key = now:sub(3)
    for _, o in ipairs(aos) do
      if o.t >= s.a and o.key:sub(1, #key) == key then return NOT_DONE[o.out] == true end
    end
    return false
  end

  -- Each segment's status from its actions: followed, reordered, other, skipped (short: flicker, not counted).
  local function judge(segs, acts, active, from, to, aos)
    local counts = { followed = 0, skipped = 0, other = 0, reordered = 0 }
    local judgedT = 0
    for i, s in ipairs(segs) do
      local q, code = questOf(s.now), keyCode(s.now)
      local on, nx, off = 0, 0, 0
      for _, a in ipairs(s.acts) do
        if a.rel == "on" then on = on + 1 elseif a.rel == "next" then nx = nx + 1 elseif a.rel == "off" then off = off + 1 end
      end
      local doneLater = segs[i + 1] ~= nil and segs[i + 1].why == "done"
      if not doneLater then
        for _, a in ipairs(acts) do
          if a.t >= s.b and ((q and a.q == q and a.kind ~= "qx") or (not q and a.key == code)) then doneLater = true break end
        end
      end
      s.active = active(math.max(s.a, from), math.min(s.b, to))
      if off == 0 and nx == 0 then
        s.status = (on > 0 or s.active >= K.FOLLOW_SHORT or #s.acts > 0) and "followed" or "short"
      elseif off == 0 then
        s.status = (on > 0 or doneLater) and "reordered" or "skipped"
      else
        s.status = (on > 0 or doneLater) and "other" or "skipped"
      end
      if s.status == "followed" and on == 0 and not doneLater and s.b < to and ignoredNow(s, aos) then
        s.status = "skipped"
      end
      if s.status ~= "short" then
        counts[s.status] = counts[s.status] + 1
        judgedT = judgedT + s.active
      end
    end
    return counts, judgedT
  end

  -- Active seconds of the union of the deviations and the skipped segments: the judged time not following.
  local function offTime(eps, segs, active, from, to)
    local iv = {}
    for _, e in ipairs(eps) do iv[#iv + 1] = { e.a, e.b + 1 } end
    for _, s in ipairs(segs) do
      if s.status == "skipped" then iv[#iv + 1] = { math.max(s.a, from), math.min(s.b, to) } end
    end
    table.sort(iv, function(x, y) return x[1] < y[1] end)
    local sum, ca, cb = 0, nil, nil
    for _, x in ipairs(iv) do
      if ca and x[1] <= cb then
        if x[2] > cb then cb = x[2] end
      else
        if ca then sum = sum + active(ca, cb) end
        ca, cb = x[1], x[2]
      end
    end
    if ca then sum = sum + active(ca, cb) end
    return sum
  end

  -- Each action against the NOW in force: on, next, off, side (a free extra at the same hub) or filler.
  local function relate(segs, acts)
    local function segAt(t)
      local lo
      for _, s in ipairs(segs) do
        if s.a < t or (lo == nil and s.a <= t) then lo = s else break end
      end
      return lo
    end
    for _, a in ipairs(acts) do
      local s = segAt(a.t)
      a.seg = s
      a.rel = s and relation(a, s.now, s.next) or "filler"
      if s and a.rel ~= "on" then
        local prev
        for i, x in ipairs(segs) do if x == s then prev = segs[i - 1] break end end
        if prev and a.t - s.a <= K.GRACE and relation(a, prev.now, prev.next) == "on" then a.rel, a.seg = "on", prev end
      end
    end
    local sideQ, onT = {}, {}
    for _, a in ipairs(acts) do if a.rel == "on" then onT[#onT + 1] = a.t end end
    for _, a in ipairs(acts) do
      -- new #115 (16c): an extra taken by habit is a side action, not a deviation: its accept always; its kills and
      -- progress when the kill counted for NOW too or you were inside NOW's area (onpath, marked at record time).
      -- Worked off the path it stays a deviation (a real detour, new #110).
      if (a.rel == "off" or a.rel == "next") and a.extra
          and ((a.kind == "qa") or (a.kind ~= "qx" and (a.onpath == "1" or a.onpath == "2"))) then
        a.rel = "side"
      end
      if a.rel == "off" or a.rel == "next" then
        local near = false
        for _, t in ipairs(onT) do if math.abs(t - a.t) <= K.SIDE_SEC then near = true break end end
        if (a.kind == "qa" or a.kind == "qt") and near then
          a.rel = "side"
          if a.q then sideQ[a.q] = a.t end
        elseif (a.kind == "qp" or a.kind == "qc") and a.q and sideQ[a.q] and a.t - sideQ[a.q] <= K.SIDE_SEC then
          a.rel = "side"
        end
      end
    end
    for _, a in ipairs(acts) do if a.seg then local sa = a.seg.acts; sa[#sa + 1] = a end end
  end

  -- Runs of off / next actions with no on action between: the deviations.
  local function episodes(acts, from)
    local eps, cur, lastOn = {}, nil, nil
    for _, a in ipairs(acts) do
      if a.rel == "on" then
        if cur then eps[#eps + 1] = cur; cur = nil end
        lastOn = a.t
      elseif a.rel == "off" or a.rel == "next" then
        if cur and a.t - cur.b > K.EP_GAP then eps[#eps + 1] = cur; cur = nil end
        if not cur then
          local start = math.max(from, a.t - K.EP_GAP)
          if a.seg and a.seg.a > start then start = a.seg.a end
          if lastOn and lastOn > start then start = lastOn end
          cur = { a = start, b = a.t, acts = {}, seg = a.seg }
        end
        cur.acts[#cur.acts + 1] = a
        cur.b = a.t
      end
    end
    if cur then eps[#eps + 1] = cur end
    return eps
  end

  -- #227: the extras that ended in [from, to] (xq records): {n, done, onPath, xp, sec, list = {{q, lv, xp, sec, path,
  -- done}}}: which pick-ups were done on the path, what they paid and how long they took, for #110's judgement.
  function A.Extras(recs, from, to)
    local ex = { n = 0, done = 0, onPath = 0, xp = 0, sec = 0, list = {} }
    for _, e in ipairs(recs) do
      local f = e[2]
      if f[1] == "xq" and e[1] >= from and e[1] <= to then
        local done = f[9] == "done"
        local it = { q = tonumber(f[3]), lv = tonumber(f[4]), xp = tonumber(f[5]) or 0, sec = tonumber(f[6]) or 0,
          path = f[10] == "1", done = done }
        ex.n, ex.xp, ex.sec = ex.n + 1, ex.xp + it.xp, ex.sec + it.sec
        if done then ex.done = ex.done + 1 end
        if it.path then ex.onPath = ex.onPath + 1 end
        ex.list[#ex.list + 1] = it
      end
    end
    return ex
  end

  -- "3 extra quests: 2 done, 2 on the path; 640 XP in 14 min", or nil without extras
  function A.ExtrasLine(ex)
    if type(ex) ~= "table" or ex.n == 0 then return nil end
    return format("%d extra quest%s: %d done, %d on the path; %d XP in %d min", ex.n, ex.n == 1 and "" or "s", ex.done,
      ex.onPath, ex.xp, floor(ex.sec / 60 + 0.5))
  end

  -- The audit of [from, to]: {active, follow (0..1 or nil), counts, episodes, xp, mist = {n, sec}, wrong = {n, sec},
  -- neutral, top = short lines of the router-wrong cases, side = s on extras, hasRec, paceXP / pureT = XP and active
  -- s while following}. paceAll: the XP/s while following over the past hours (the plan rate when rn has none).
  function A.Run(from, to, paceAll)
    local recs = A.Collect(from, to)
    local active = activeFn(recs)
    local rtrack, acts, ctx, aos = tracks(recs, from)
    local segs = {}
    for i, r in ipairs(rtrack) do
      local b = rtrack[i + 1] and rtrack[i + 1].t or to
      if b > from and r.t < to then
        r.a, r.b, r.acts = r.t, b, {}
        segs[#segs + 1] = r
      end
    end
    relate(segs, acts)
    local counts, judgedT = judge(segs, acts, active, from, to, aos)
    local paceXP, pureT = 0, 0
    for _, a in ipairs(acts) do
      if a.seg and a.seg.status == "followed" then paceXP = paceXP + (a.xp or 0) end
    end
    for _, s in ipairs(segs) do if s.status == "followed" then pureT = pureT + s.active end end
    local pace = pureT >= 300 and paceXP / pureT or nil -- the XP rate while following: a rebuilt track's plan rate
    local eps = episodes(acts, from)
    local res = { from = from, to = to, active = active(from, to), counts = counts, episodes = {}, xp = 0,
      mist = { n = 0, sec = 0 }, wrong = { n = 0, sec = 0 }, neutral = 0, top = {}, hasRec = #segs > 0,
      paceXP = paceXP, pureT = pureT, judgedT = judgedT }
    for _, a in ipairs(acts) do res.xp = res.xp + (a.xp or 0) end
    -- new #115: the s spent on extras are not in the plan's price: they come off the stay's followed s (followedSecs;
    -- a stay of mostly extras teaches nothing). A kill that counted for NOW too (onpath 1) is free.
    local side, prevT = 0, nil
    for _, a in ipairs(acts) do
      if a.extra and a.rel == "side" and a.onpath ~= "1" and prevT then
        side = side + math.min(a.t - prevT, 20)
      end
      prevT = a.t
    end
    res.side = side
    res.extras = A.Extras(recs, from, to)
    res.follow = judgedT > 0 and math.max(0, judgedT - offTime(eps, segs, active, from, to)) / judgedT or nil
    for _, e in ipairs(eps) do
      local T = active(e.a, e.b + 1)
      local xp, xq, xk = 0, 0, 0
      for _, a in ipairs(acts) do
        if a.t > e.a and a.t <= e.b + 1 then
          xp = xp + (a.xp or 0)
          if a.xk == "quest" then xq = xq + (a.xp or 0) elseif a.xk == "kill" then xk = xk + (a.xp or 0) end
        end
      end
      local s = e.seg
      local lam
      if s and s.lvlSec and s.xpLeft and s.lvlSec > 0 then lam = s.xpLeft / s.lvlSec
      elseif s and s.nowSec and s.nowXP and s.nowSec > 0 and s.nowXP > 0 then lam = s.nowXP / s.nowSec
      else lam = paceAll or pace end
      local allNext, reo = true, nil
      for _, a in ipairs(e.acts) do if a.rel ~= "next" then allNext = false end end
      if allNext and s then
        local sum, okAll, any = 0, true, false
        for _, k in ipairs(s.next) do
          local kq = questOf(k)
          for _, a in ipairs(e.acts) do
            if kq and a.q == kq then
              any = true
              if s.secs[k] then sum = sum + s.secs[k] else okAll = false end
              break
            end
          end
        end
        if any and okAll then reo = sum end
      end
      local label, delta = A.Verdict(T, xp, lam, reo)
      local ep = { a = e.a, b = e.b, T = T, xp = xp, xpQuest = xq, xpKill = xk, lam = lam, verdict = label, delta = delta,
        now = s and s.now or "-", did = e.acts[1] and e.acts[1].key or "?", kind = allNext and "reordered" or "other" }
      if label == "player-mistake" then
        res.mist.n, res.mist.sec = res.mist.n + 1, res.mist.sec + delta
      elseif label == "router-wrong" then
        ep.cause = causeOf(ep, ctx)
        res.wrong.n, res.wrong.sec = res.wrong.n + 1, res.wrong.sec - delta
        if #res.top < 3 then
          res.top[#res.top + 1] = format("%s>%s -%dm %s", ep.now, ep.did, floor(-delta / 60 + 0.5), ep.cause)
        end
      else
        res.neutral = res.neutral + 1
      end
      res.episodes[#res.episodes + 1] = ep
    end
    return res
  end

  -- "Last hour: followed 80% of 12 steps (48 min; tips not counted); 2 detours cost ~6 min; 1 of your choices beat the
  -- plan by 4 min - noted for the router" (#165: says what it counted)
  function A.Line(res, head)
    head = head or "Last hour"
    if not res.hasRec or not res.follow then return head .. ": nothing to compare yet (no route recommendations)" end
    local c, n = res.counts or {}, 0
    for _, v in pairs(c) do n = n + v end
    local parts = { format("followed %d%% of %d step%s (%d min; tips not counted)", floor(100 * res.follow + 0.5), n,
      n == 1 and "" or "s", floor((res.judgedT or 0) / 60 + 0.5)) }
    if res.mist.n > 0 then
      parts[#parts + 1] = format("%d detour%s cost ~%d min", res.mist.n, res.mist.n == 1 and "" or "s",
        math.max(1, floor(res.mist.sec / 60 + 0.5)))
    end
    if res.wrong.n > 0 then
      parts[#parts + 1] = format("%d of your choices beat the plan by %d min - noted for the router", res.wrong.n,
        math.max(1, floor(res.wrong.sec / 60 + 0.5)))
    end
    if res.mist.n == 0 and res.wrong.n == 0 then parts[#parts + 1] = "no costly detours" end
    parts[#parts + 1] = A.ExtrasLine(res.extras)
    return head .. ": " .. table.concat(parts, "; ")
  end

  local function state()
    if type(DingRushLog) ~= "table" then return nil end
    local st = DingRushLog.audit
    if type(st) ~= "table" then
      st = { from = time(), act = 0, hours = {} }
      DingRushLog.audit = st
    end
    if type(st.hours) ~= "table" then st.hours = {} end
    st.from, st.act = tonumber(st.from) or time(), tonumber(st.act) or 0
    return st
  end
  A.State = state

  -- The hour (save = true: the compact summary is kept and the window starts again) or /dr audit (said and
  -- recorded only). Both write an au record.
  function A.Report(save, head)
    local st = state()
    if not (st and DR.session) then return nil end
    local to = time()
    local pt = tonumber(st.pt) or 0
    local ok, res = pcall(A.Run, st.from, to, pt >= 1800 and (tonumber(st.px) or 0) / pt or nil)
    if not ok then DR:Error("audit", res) return nil end
    local line = A.Line(res, head)
    DR.Print(line)
    local c = res.counts
    local pct = res.follow and floor(100 * res.follow + 0.5) or nil
    Rec("au", floor(res.active + 0.5), pct, c.followed, c.skipped, c.other, c.reordered, res.mist.n,
      floor(res.mist.sec + 0.5), res.wrong.n, floor(res.wrong.sec + 0.5), res.neutral, floor(res.xp + 0.5))
    if save then
      local hours = st.hours
      hours[#hours + 1] = { t = to, from = st.from, a = floor(res.active + 0.5), f = pct,
        n = format("%d/%d/%d/%d", c.followed, c.skipped, c.other, c.reordered), m = res.mist.n,
        ms = floor(res.mist.sec + 0.5), w = res.wrong.n, ws = floor(res.wrong.sec + 0.5), u = res.neutral,
        xp = floor(res.xp + 0.5), top = #res.top > 0 and res.top or nil }
      while #hours > K.HOURS_KEEP do table.remove(hours, 1) end
      st.from, st.act = to, 0
      -- the pace while following, over the last hours (halved past PACE_KEEP s so it follows the levels)
      st.px, st.pt = (tonumber(st.px) or 0) + res.paceXP, pt + res.pureT
      if st.pt > K.PACE_KEEP then st.px, st.pt = st.px / 2, st.pt / 2 end
    end
    return res, line
  end

  -- Every 10 s: count the active play (the navigator's clock); at AUDIT_EVERY s the hour is audited (out of combat).
  local lastActive
  function A.Tick()
    local st = state()
    local N = DR.Nav
    if not (st and DR.session and N and N.session) then return end
    local a = tonumber(N.session.active) or 0
    if lastActive and a > lastActive and a - lastActive <= 60 then st.act = st.act + (a - lastActive) end
    lastActive = a
    if st.act >= K.AUDIT_EVERY and not DR.Plain(UnitAffectingCombat("player")) then A.Report(true) end
  end
  C_Timer.NewTicker(10, DR.Safe("audit tick", function() A.Tick() end))

  DR.commands.audit = function(rest)
    local st = state()
    if not st then return end
    if rest == "last" then
      local hs = st.hours
      if #hs == 0 then DR.Print("no hourly audit yet") return end
      for i = math.max(1, #hs - 2), #hs do
        local h = hs[i]
        DR.Print(format("%s: followed %s%%, %s detours ~%d min, %s better than the plan ~%d min%s",
          date("%m-%d %H:%M", h.t or 0), tostring(h.f or "?"), tostring(h.m or 0), floor((h.ms or 0) / 60 + 0.5),
          tostring(h.w or 0), floor((h.ws or 0) / 60 + 0.5),
          type(h.top) == "table" and #h.top > 0 and (" (" .. table.concat(h.top, ", ") .. ")") or ""))
      end
      return
    end
    A.Report(false, format("Since %s (%d active min)", date("%H:%M", st.from), floor(st.act / 60 + 0.5)))
  end
end

