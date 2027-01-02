-- Nav, part 4/9 (#153): XP and pace, the adjuster rules, re-sequencing, prerequisites (#158).
local _, DR = ...
local Nav = DR.Nav
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local concat, tremove = table.concat, table.remove
-- #153: the earlier parts' locals (Nav._)
local say, myLevel, myXP, myXPMax, flag = Nav._.say, Nav._.myLevel, Nav._.myXP, Nav._.myXPMax, Nav._.flag
local maxSeen, xpForLevel, state, hearthCooldown = Nav._.maxSeen, Nav._.xpForLevel, Nav._.state, Nav._.hearthCooldown
local turnedIn, inLog, objectivesDone, questInfo = Nav._.turnedIn, Nav._.inLog, Nav._.objectivesDone, Nav._.questInfo
local stepXP, questFactor, indexRoute, QUESTSTEP = Nav._.stepXP, Nav._.questFactor, Nav._.indexRoute, Nav._.QUESTSTEP
local condFails, addHistory, startStep = Nav._.condFails, Nav._.addHistory, Nav._.startStep
---------------------------------------------------------------------------
-- XP, pace and kills
---------------------------------------------------------------------------
Nav.session = { gain = 0, active = 0 }
local lastAbs, lastLevel = nil, nil; Nav._.lastActive, Nav._.lastXPTime = 0, 0

local function absXP(level, xp)
  local total = xp
  for l = 1, level - 1 do total = total + xpForLevel(l) end
  return total
end

local function onGain(d)
  local n = state()
  Nav.session.gain = Nav.session.gain + d
  if n then n.stepGain = (n.stepGain or 0) + d end
  Nav._.lastXPTime = GetTime()
end

function Nav:PollXP()
  local lvl, xp, mx = myLevel(), myXP(), myXPMax()
  if not lvl or not xp then return end
  if mx and mx > 0 then maxSeen[lvl] = mx end
  local a = absXP(lvl, xp)
  if lastAbs and lastLevel then
    local d = a - lastAbs
    -- UnitLevel can lag the XP wrap for a moment; a drop means "not settled yet".
    if d < 0 then return end
    if d > 0 then onGain(d) end
  end
  lastAbs, lastLevel = a, lvl
end

-- XP/h over active time (gaps over 120 s without moving, combat or XP don't count).
function Nav:Pace()
  local s = self.session
  local h = s.active / 3600
  local xph = s.active >= 60 and s.gain / h or 0 -- under a minute is noise
  return xph, s.active / 60
end

-- Rolling XP/h over the last 30 active minutes (samples every 10 s from the tick).
-- #261: registered as NavRules (the pace window, the prerequisite cache and guard)
local RulesK = { PACE_WINDOW = 1800, PRE_SEC = 5, PRE_AHEAD = 6 }
Nav.RulesK = RulesK
Nav.paceRing = {}
function Nav:PaceSample()
  local s, r = self.session, self.paceRing
  r[#r + 1] = { a = s.active, g = s.gain }
  while #r > 1 and s.active - r[2].a >= RulesK.PACE_WINDOW do tremove(r, 1) end
  local okB, errB = pcall(self.BehindSample, self)
  if not okB then DR:Error("nav behind", errB) end
end

-- new #158: "Behind plan" holds for BEHIND_HOLD active s of your 30-minute pace under the plan (DR.BehindPlan against
-- DR.PlanXPH) before the tip shows; a change of the held state runs Adjust again (it runs on step changes only).
Nav.BEHIND_HOLD = 300
-- #281 (Plan.K.behindDrift): behind when the plan's arrival drifted past BEHIND_DRIFT_MIN minutes of its own schedule
-- (Plan.DriftLadder: held hand-ins counted), never on a pace. nil without the switch or a plan's drift: the pace rule.
Nav.BEHIND_DRIFT_MIN = 10
-- #1162: at the top level there is no "to 60": no pace, drift or behind-plan alert.
function Nav.AtMax() return (tonumber(myLevel()) or 0) >= 60 end
function Nav.BehindDrift()
  if Nav.AtMax() then return nil end
  local Pl = DR.Plan
  if not (Pl and Pl.K and Pl.K.behindDrift and Pl.Get and Pl.DriftLadder) then return nil end
  return Pl.DriftLadder(Pl.Get())
end
-- #296: the plan's drift the window shows (seconds, positive: behind), switch or not; nil without a plan's drift.
function Nav.DriftNow()
  if Nav.AtMax() then return nil end
  local Pl = DR.Plan
  if not (Pl and Pl.Get and Pl.DriftShown) then return nil end
  return Pl.DriftShown(Pl.Get())
end
function Nav:BehindSample()
  local s, r = self.session, self.route
  local d = Nav.BehindDrift()
  local behind
  if Nav.AtMax() then
    behind = false
  elseif d then
    behind = d > Nav.BEHIND_DRIFT_MIN * 60
  else
    local p30 = self.Pace30 and self:Pace30()
    local cur = r and self:Current()
    behind = p30 and r and DR.BehindPlan and DR.BehindPlan(p30, r, cur and cur.type) or false
  end
  if behind then self.behindFrom = self.behindFrom or s.active else self.behindFrom = nil end
  local held = behind and s.active - self.behindFrom >= Nav.BEHIND_HOLD or false
  -- (the minutes shown are refreshed when they move by 5)
  local moved = held and d and self.behindMin and math.abs(floor(d / 60 + 0.5) - self.behindMin) >= 5
  if held ~= (self.behindHeld or false) or moved then
    self.behindHeld = held
    if r then self:Adjust() end
  end
end
-- The "Behind plan" tip while held -> key, text, or nil. #281: with a plan's drift (Nav.BehindDrift), the minutes the
-- arrival at 60 moved. Else (new #158) your 30-minute pace (the bar's) under the route's Monte Carlo P10 (v2 routes),
-- else under 80 % of the plan's rate (DR.BehindPlan).
function Nav:BehindTip(r)
  if Nav.AtMax() then self.behindMin = nil return nil end
  local drift = Nav.BehindDrift()
  self.behindMin = nil
  if drift then
    if not (self.behindHeld and drift > Nav.BEHIND_DRIFT_MIN * 60) then return nil end
    self.behindMin = floor(drift / 60 + 0.5)
    return "pace:drift:" .. floor(drift / 1800), format("Behind plan: +%d min to 60", self.behindMin)
  end
  local xph, activeMin = self:Pace()
  local p30 = self.Pace30 and self:Pace30()
  if p30 then xph = p30 end
  local pred = DR.PlanXPH and DR.PlanXPH(r) or tonumber(r.predictedXPH)
  if not (pred and pred > 0 and activeMin >= 20 and p30 and self.behindHeld) then return nil end
  return "pace:" .. floor(activeMin / 60), format("Behind plan (%s vs %s XP/h)", Nav.FmtK(xph), Nav.FmtK(pred))
end
function Nav:Pace30()
  local s, r = self.session, self.paceRing
  local base = { a = 0, g = 0 }
  for k = 1, #r do
    if s.active - r[k].a <= RulesK.PACE_WINDOW then base = r[k] break end
  end
  local da = s.active - base.a
  if da < 300 then return nil end -- under 5 active minutes: not a pace yet ("You -")
  return (s.gain - base.g) / da * 3600
end

function Nav:MobXP()
  local k = self.kills
  if #k >= 3 then
    local sum = 0
    for _, v in ipairs(k) do sum = sum + v end
    return sum / #k
  end
  local r = self.route
  local m = r and r.mobXP
  if type(m) ~= "table" then return nil end
  local map = DR.Pos()
  local s = self:Current()
  return (map and m[map]) or (s and s.map and m[s.map]) or nil
end

---------------------------------------------------------------------------
-- Adjuster rules (DESIGN.md 4.8): lines for the window, chat once per new key
---------------------------------------------------------------------------
local function xpToReach(target)
  local lvl = myLevel()
  local need = myXPMax() - myXP()
  for l = lvl + 1, target - 1 do need = need + xpForLevel(l) end
  return need
end

-- Quests in the log and the most it can hold.
local function questLogCount()
  if not (C_QuestLog and C_QuestLog.GetInfo) then return nil end
  local have = 0
  local infos = DR.QuestLogInfos() -- #177: kept per quest log change
  for k = 1, infos.n do
    local info = infos[k]
    if info and not info.isHeader and not info.isHidden then have = have + 1 end
  end
  local cap = C_QuestLog.GetMaxNumQuestsCanAccept and DR.Plain(C_QuestLog.GetMaxNumQuestsCanAccept())
  if type(cap) ~= "number" or cap <= 0 then
    -- Forever's log holds 40 (#38); Classic's MAX_QUESTS (20) is wrong here.
    local m = Nav.route and type(Nav.route.model) == "table" and tonumber(Nav.route.model.logCap)
    cap = m or 40
  end
  return have, cap
end
Nav.LogCount = questLogCount -- #86

-- Free slots in normal bags (0-4); nil when the API is missing.
local function bagFreeSlots()
  local f = (C_Container and C_Container.GetContainerNumFreeSlots) or GetContainerNumFreeSlots
  if not f then return nil end
  local free = 0
  for bag = 0, 4 do
    local ok, n, kind = pcall(f, bag)
    n = DR.Plain(n)
    if ok and type(n) == "number" and (kind == nil or kind == 0) then free = free + n end
  end
  return free
end

function Nav:Adjust()
  local lines, keys = {}, {}
  local function add(key, text) lines[#lines + 1] = text; keys[#keys + 1] = key end
  local s, i = self:Current()
  local r = self.route
  if r and s then
    local lvl, xp, xpMax = myLevel(), myXP(), myXPMax()

    -- (c) Hearthstone cooldown
    if s.type == "HEARTH" then
      local cd = hearthCooldown()
      if cd and cd > 0 then
        -- The planner says how long the hearth is worth waiting for (step.wait) and what it saves.
        local wait, save = tonumber(s.wait), tonumber(s.save)
        if wait and cd <= wait then
          add("hearth:" .. i, format("Hearthstone ready in %s: worth the wait%s", Nav.FmtTime(cd),
            save and format(" (saves ~%d min)", max(1, floor(save / 60 + 0.5))) or ""))
        else
          add("hearth:" .. i, format("Hearthstone ready in %s; meanwhile: %s", Nav.FmtTime(cd), s.fallback or "run or fly"))
        end
      end
    end

    -- (h) the router's leave-rule offer for the current visit
    local R = DR.Router
    local leave = R and R.LeaveOffer and R:LeaveOffer()
    if leave and s.type == "COMPLETE" then add("leave:" .. tostring(s.q), leave) end

    -- (a) level-gate look-ahead
    if s.type == "COMPLETE" or s.type == "GRIND" then
      local turnXP = 0
      for j = i, min(#self.steps, i + Nav.CoreK.GATE_LOOKAHEAD) do
        local t = self.steps[j]
        if t.type == "TURNIN" and t.q and not turnedIn(t.q) then turnXP = turnXP + stepXP(t) end
        if t.type == "ACCEPT" and t.q and not inLog(t.q) and not turnedIn(t.q) then
          local qi = questInfo(t.q)
          local req = qi and tonumber(qi.req)
          if req and req > lvl then
            local need = xpToReach(req) - turnXP
            if need > 0 then
              local mob = self:MobXP()
              local name = t.name or Nav.QuestName(t.q)
              -- Only worth saying when it's a handful of kills; a bigger gap is the planner's job.
              if mob and mob > 0 then
                local k = ceil(need / mob)
                if k <= Nav.CoreK.GATE_MAX_KILLS then
                  add("gate:" .. t.q, format("Kill ~%d more here (~%s XP) and you'll be %d before %s", k, Nav.FmtK(need), req, name))
                end
              elseif need <= Nav.CoreK.GATE_MAX_XP then
                add("gate:" .. t.q, format("%s XP short of %d for %s: kill a few more here", Nav.FmtK(need), req, name))
              end
            end
            break
          end
        end
      end
    end

    -- (b) turn-in order before a level-up
    local pending, sum = {}, 0
    for q, at in pairs(self.turninAt) do
      if at >= i and not turnedIn(q) and objectivesDone(q) then
        local x = stepXP(self.steps[at])
        pending[#pending + 1] = { q = q, at = at, xp = x }
        sum = sum + x
      end
    end
    local toLevel = xpMax - xp
    if #pending > 1 and toLevel < sum and lvl < 60 then
      local npc, same = nil, true
      for _, p in ipairs(pending) do
        local pn = self.steps[p.at].npc
        if pn == nil then same = false
        elseif npc == nil then npc = pn
        elseif pn ~= npc then same = false end
      end
      if not same then
        table.sort(pending, function(a, b) return a.at < b.at end)
        local losers = {}
        for _, p in ipairs(pending) do
          local qi = questInfo(p.q)
          local ql = qi and tonumber(qi.level)
          local gray = qi and tonumber(qi.gray)
          if (ql and questFactor(ql, lvl + 1) < questFactor(ql, lvl)) or (gray and lvl + 1 >= gray) then
            losers[#losers + 1] = self.steps[p.at].name or Nav.QuestName(p.q)
          end
        end
        if #losers > 0 then
          add("order:" .. lvl, format("Level %d in %s XP: turn in %s first (less XP after the ding)",
            lvl + 1, Nav.FmtK(toLevel), concat(losers, ", ")))
        end
      end
    end

    -- (d) pace
    local bKey, bText = self:BehindTip(r)
    if bKey then add(bKey, bText) end

    -- (e) quest log full before an ACCEPT
    if s.type == "ACCEPT" and s.q and not inLog(s.q) and not turnedIn(s.q) then
      local have, cap = questLogCount()
      if have and have >= cap then
        add("logfull:" .. i, format("Quest log full (%d/%d): abandon one before accepting %s", have, cap,
          s.name or Nav.QuestName(s.q)))
      end
    end
  end

  -- (g) quest log nearly full: offer to drop the quests this route doesn't use
  self.dropOffer = nil
  local haveQ, capQ = questLogCount()
  -- #144: "nearly full" keeps DR.LogFree free slots (default 2); route.abandonWhy says why each quest goes
  local keepFree = DR.LogFree and DR.LogFree() or 2
  if r and haveQ and haveQ >= capQ - keepFree and type(r.abandon) == "table" then -- #32: no route, no offer
    local ids, names, whys = {}, {}, {}
    local aw = type(r.abandonWhy) == "table" and r.abandonWhy or {}
    for _, q in ipairs(r.abandon) do
      local inLogNow = C_QuestLog.GetLogIndexForQuestID and C_QuestLog.GetLogIndexForQuestID(q)
      local busy = (self.progress and self.progress[q] and #self.progress[q] > 0) or (s and s.q == q)
      if inLogNow and not busy and not (C_QuestLog.IsComplete and C_QuestLog.IsComplete(q)) then
        ids[#ids + 1] = q
        names[#names + 1] = (C_QuestLog.GetTitleForQuestID and C_QuestLog.GetTitleForQuestID(q)) or Nav.QuestName(q)
        whys[#ids] = aw[q]
      end
    end
    if #ids > 0 then
      self.dropOffer = { ids = ids, names = names, have = haveQ, cap = capQ, whys = whys }
    end
  end
  -- #68: quests not worth their time (Waste.lua) come first, merged with the log-cap list
  local room = r and DR.Waste and not (DR.PlanPool and DR.PlanPool.Shut.Unseen()) -- #1577: nothing is given up for a quest not seen offered
  if room then
    local okW, offer = pcall(DR.Waste.Offer, DR.Waste, self, self.dropOffer, haveQ, capQ)
    if okW then self.dropOffer = offer else DR:Error("nav waste", offer) end
  end
  -- new #115: a stay left for good, or a full log: the clean-up popup once per stay, at a quiet moment; while it
  -- waits (combat, flight, a hub's batch of accepts) the offer rides the tip row, after any other drop offer
  if room and DR.Waste.Proactive then
    local okP, wait = pcall(DR.Waste.Proactive, DR.Waste, self, haveQ, capQ)
    if not okP then DR:Error("nav waste stay", wait)
    elseif wait and not self.dropOffer then self.dropOffer = wait end
  end

  -- (f) bags full: quest items and loot won't fit
  local free = bagFreeSlots()
  if free == 0 then add("bagsfull:" .. floor(GetTime() / 600), "Bags full: quest items won't fit; sell or delete something") end
  self.adjust = lines
  for k = 1, #keys do
    if not self.adjSeen[keys[k]] then
      self.adjSeen[keys[k]] = true
      say("|cffffa040" .. lines[k] .. "|r")
    end
  end
end

-- Position-aware re-sequencing (SPEC.md section 5): far from the current step with ready steps close by, pull their
-- hub forward. The order lives in nav.order.
local RANK = { ACCEPT = 1, COMPLETE = 2, TURNIN = 3 }

-- #158: prerequisites, from the first source that knows: 1. the route's quests table (requires: all, requiresAny: one);
-- 2. QuestieDB via the live router's facts (preQuestGroup: all, preQuestSingle: one); 3. a quest whose nextQuestInChain
-- is q, in the log or the route; 4. a same-name quest in the log or turned in before q (Worgen in the Woods 222 -> 223).
do -- (its own scope: the main chunk is at Lua's 200 locals)
Nav.preCache = { t = -math.huge, map = {} }

local logIds = DR.LogQuestIds -- #186

local function questFacts(q)
  local RP = DR.Replan
  local f = RP and RP.LiveFacts
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, q)
  return ok and type(v) == "table" and v or nil
end

local function idList(v, out)
  if type(v) ~= "table" then return end
  for _, p in pairs(v) do
    p = tonumber(p)
    if p and p ~= 0 then out[#out + 1] = math.abs(p) end
  end
end

-- #1316: pr, "one of them" dropped when "all of them" holds one of it: it is met with it and asks for no more
local function oneOf(pr)
  for _, p in ipairs(pr.any) do
    for _, a in ipairs(pr.all) do if a == p then pr.any = {} return pr end end
  end
  return pr
end

-- does the quest of facts f need q first
local function names(f, q)
  for _, list in ipairs({ type(f.preG) == "table" and f.preG or {}, type(f.pre1) == "table" and f.pre1 or {} }) do
    for _, p in pairs(list) do if tonumber(p) == q then return true end end
  end
  return false
end

local function findPrereqs(q)
  local r = Nav.route
  local qi = questInfo(q)
  if type(qi) == "table" and (type(qi.requires) == "table" or type(qi.requiresAny) == "table") then
    local pr = { all = {}, any = {}, src = 1 }
    idList(qi.requires, pr.all)
    idList(qi.requiresAny, pr.any)
    if #pr.all + #pr.any > 0 then return oneOf(pr) end
  end
  local f = questFacts(q)
  if f then
    local pr = { all = {}, any = {}, src = 2 }
    idList(f.preG, pr.all)
    idList(f.pre1, pr.any)
    if #pr.all + #pr.any > 0 then return oneOf(pr) end
  end
  -- (a quest you have needs nothing more: the guesses below are for one you are yet to take)
  if inLog(q) or turnedIn(q) then return nil end
  -- 3. the chain: the quests in the log and in the route that name q as their next one
  local cand, seen = {}, { [q] = true }
  for _, p in ipairs(logIds()) do
    if not seen[p] then seen[p] = true; cand[#cand + 1] = p end
  end
  for p in pairs(Nav.names) do
    if not seen[p] then seen[p] = true; cand[#cand + 1] = p end
  end
  local any = {}
  for _, p in ipairs(cand) do
    local fp = questFacts(p)
    -- (a breadcrumb names the quest it leads to as its next one too, but that quest doesn't need it)
    -- (#1316: nor does it need one that needs it: Highland Hides 98815 comes after 484 and names it as its next)
    if fp and tonumber(fp.nxt) == q and tonumber(fp.crumb) ~= q and not names(fp, q) then any[#any + 1] = p end
  end
  if #any > 0 then return { all = {}, any = any, src = 3 } end
  -- 4. QuestieDB has no q: a quest of the same name, in the log or turned in by the route before q's accept
  if f then return nil end
  local name = Nav.names[q]
  if type(name) ~= "string" or name == "" or not r then return nil end
  local low, acc = name:lower(), Nav.acceptAt[q]
  local qIdx = acc and Nav.steps[acc] and Nav.steps[acc]._idx
  for _, p in ipairs(cand) do
    if p ~= q then
      local pn = Nav.names[p]
      if not pn and inLog(p) then
        local t = C_QuestLog and C_QuestLog.GetTitleForQuestID and DR.Plain(C_QuestLog.GetTitleForQuestID(p))
        pn = type(t) == "string" and t or nil
      end
      if type(pn) == "string" and pn:lower() == low then
        local ti = Nav.turninAt[p]
        local pIdx = ti and Nav.steps[ti] and Nav.steps[ti]._idx
        if inLog(p) or (qIdx and pIdx and pIdx < qIdx) then any[#any + 1] = p end
      end
    end
  end
  if #any > 0 then return { all = {}, any = any, src = 4 } end
  return nil
end

-- -> {all = {...}, any = {...}, src = 1..4} or nil; cached per route for PRE_SEC.
function Nav.Prereqs(q)
  q = tonumber(q)
  if not q then return nil end
  local c, now = Nav.preCache, GetTime and GetTime() or 0
  if c.route ~= Nav.route or now - c.t > RulesK.PRE_SEC then
    c.route, c.t, c.map = Nav.route, now, {}
  end
  local v = c.map[q]
  if v == nil then
    v = findPrereqs(q) or false
    c.map[q] = v
  end
  return v or nil
end

-- new #115: q's part (i, n) of a chain that keeps one name over several quests ("The Bloodsail Buccaneers",
-- five); nil when alone under its name or unchained. Walks back through the prerequisites whose next quest is
-- the one in hand, then forward through each next quest. Cached per route for 30 s (the facts may load late).
function Nav.ChainPart(q)
  q = tonumber(q)
  if not q then return nil end
  local now = GetTime and GetTime() or 0
  local c = Nav.partCache
  if not c or c.route ~= Nav.route or now - c.t > 30 then
    c = { route = Nav.route, t = now, map = {} }
    Nav.partCache = c
  end
  local v = c.map[q]
  if v == nil then
    v = false
    if questFacts(q) then
      local head, seen = q, { [q] = true }
      for _ = 1, 12 do
        local f, pred = questFacts(head), nil
        local cand = {}
        if f then idList(f.pre1, cand); idList(f.preG, cand) end
        for _, p in ipairs(cand) do
          local fp = questFacts(p)
          if fp and tonumber(fp.nxt) == head and not seen[p] then pred = p break end
        end
        if not pred then break end
        seen[pred] = true
        head = pred
      end
      local list, cur, seen2 = {}, head, {}
      for _ = 1, 14 do
        if not cur or seen2[cur] then break end
        seen2[cur] = true
        list[#list + 1] = cur
        local f = questFacts(cur)
        cur = f and tonumber(f.nxt) or nil
        if cur == 0 then cur = nil end
      end
      -- (names from the router's facts, the route's only without them: a part handed in or off the route
      -- still counts, and the numbers hold across replans)
      local function nameOf(p)
        local fp = questFacts(p)
        local nm = fp and type(fp.name) == "string" and fp.name ~= "" and fp.name or Nav.QuestName(p)
        return tostring(nm or ""):lower()
      end
      local name = nameOf(q)
      local n, at = 0, nil
      for _, p in ipairs(list) do
        if nameOf(p) == name then
          n = n + 1
          if p == q then at = n end
        end
      end
      if at and n > 1 then v = { at, n } end
    end
    c.map[q] = v
  end
  if v then return v[1], v[2] end
  return nil
end

-- The prerequisites of q still open: not turned in (nor in `done`, quests a plan turns in before). An
-- empty list when q may be taken; with "one of them" open, all of that list. And how many of them it takes (#1236).
function Nav.OpenPrereqs(q, done)
  local pr = Nav.Prereqs(q)
  local out = {}
  if not pr then return out, 0 end
  local function ok(p) return turnedIn(p) or (done ~= nil and done[p] and true or false) end
  for _, p in ipairs(pr.all) do if not ok(p) then out[#out + 1] = p end end
  local least = #out
  if #pr.any > 0 then
    local have = false
    for _, p in ipairs(pr.any) do if ok(p) then have = true break end end
    if not have then
      least = least + 1
      for _, p in ipairs(pr.any) do out[#out + 1] = p end
    end
  end
  return out, least
end
end

-- Can step s be done right now, wherever it sits in the route?
function Nav:Ready(s, i)
  if not s or not s.q or condFails(s.cond) or self:Dead(s, i) then return false end
  local q = s.q
  if self:IsDeferred(q) then return false end -- the router put it off (gate, deaths, leave rule)
  if s.type == "ACCEPT" then
    if inLog(q) or turnedIn(q) then return false end
    local qi = questInfo(q) or {}
    local req = tonumber(qi.req)
    if req and myLevel() < req then return false end
    if #Nav.OpenPrereqs(q) > 0 then return false end -- #158: route data, QuestieDB, the chain, the route's order
    local have, cap = questLogCount()
    return not have or have < cap
  elseif s.type == "COMPLETE" then
    return inLog(q) and not self:Satisfied(s, false, i)
  elseif s.type == "TURNIN" then
    return objectivesDone(q) and not turnedIn(q)
  end
  return false -- RUN, FLY, HEARTH and the rest are never ready on their own
end

-- May step k (index ki) move in front of the not-moving steps between `from` and ki?
-- allowDungeon: the player is doing it already (focus), so a DUNGEON block may stay behind.
-- near: NearFirst asks (a free action next to you is on the way: dungeon mode "on the way" lets it in).
function Nav:CanJump(k, ki, from, moving, allowDungeon, near)
  -- new #42: dungeon mode's block stays first: a step outside it never jumps an open step of it
  local D = DR.Dungeon
  if D and D.Blocks then
    local okB, blocked = pcall(D.Blocks, D, self, k, ki, from, moving, near)
    if okB and blocked then return false end
  end
  -- #158: the prerequisites from every source (Nav.Prereqs), not only the route's quests table
  local pr = k.q and Nav.Prereqs(k.q)
  local needs = {}
  for _, list in ipairs({ pr and pr.all, pr and pr.any }) do
    if type(list) == "table" then for _, r in ipairs(list) do needs[r] = true end end
  end
  for t = from, ki - 1 do
    local s = self.steps[t]
    if not moving[t] and not self:Satisfied(s, false, t) then
      if s.type == "DUNGEON" and not allowDungeon then return false end
      if s.q == k.q and RANK[s.type] and RANK[s.type] < (RANK[k.type] or 0) then return false end
      if s.q and needs[s.q] then return false end
    end
  end
  return true
end

-- #158: the prerequisite guard (StepChanged): the current step and the next PRE_AHEAD never ask for a quest whose
-- prerequisite isn't turned in; such a step moves, with the quests that need it, behind the prerequisite's last open step
-- (or to the end). A prerequisite in neither log nor route leaves it alone: the data may be wrong, the NPC tells.
do
Nav.preSaid = {}
function Nav:PrereqGuard()
  local n, r = state(), self.route
  if self.inPrereq or not (n and r) then return false end
  self.inPrereq = true
  local moved = false
  local ok, err = pcall(function()
    local seen = {}
    for _ = 1, 12 do
      local i = n.step
      -- the first step in the window that waits for a prerequisite still ahead (or in the log)
      local j0, open, after
      for j = i, min(#self.steps, i + RulesK.PRE_AHEAD) do
        local s = self.steps[j]
        local q = s and s.q
        if q and QUESTSTEP[s.type] and not seen[q] and not (j == i and n.hold == i)
          and not (inLog(q) or turnedIn(q)) and not self:Dead(s, j) then
          local o, least = Nav.OpenPrereqs(q)
          if #o > 0 then
            local need = {}
            for _, p in ipairs(o) do need[p] = true end
            local last
            for k = j + 1, #self.steps do
              local t = self.steps[k]
              if t.q and need[t.q] and QUESTSTEP[t.type] and not self:Satisfied(t, false, k) and not self:Dead(t, k) then
                last = k
              end
            end
            if not last then
              -- (#216: each one's hand-in already in front of it: the order holds)
              local front = 0
              for k = i, j - 1 do
                local t = self.steps[k]
                if t.q and need[t.q] and t.type == "TURNIN" then need[t.q], front = false, front + 1 end
              end
              if front < least then
                for _, p in ipairs(o) do if inLog(p) then last = #self.steps break end end
              end
            end
            if last and last > j then j0, open, after = j, o, last break end
          end
        end
      end
      if not j0 then break end
      local q = self.steps[j0].q
      seen[q] = true
      -- q and the quests that need it (theirs come after its turn-in), never a prerequisite of q itself
      local set, need = { [q] = true }, {}
      for _, p in ipairs(open) do need[p] = true end
      for _ = 1, 10 do
        local grew = false
        for k = j0 + 1, after do
          local t = self.steps[k]
          local x = t.q
          if x and not set[x] and not need[x] and QUESTSTEP[t.type] and not (inLog(x) or turnedIn(x)) then
            local pr = Nav.Prereqs(x)
            for _, list in ipairs({ pr and pr.all or {}, pr and pr.any or {} }) do
              for _, p in ipairs(list) do if set[p] then set[x], grew = true, true end end
            end
          end
        end
        if not grew then break end
      end
      local view, block = {}, {}
      for k = 1, j0 - 1 do view[#view + 1] = self.steps[k] end
      for k = j0, after do
        local t = self.steps[k]
        if t.q and set[t.q] and QUESTSTEP[t.type] and not self:Satisfied(t, false, k) then
          block[#block + 1] = t
        else
          view[#view + 1] = t
        end
      end
      for _, t in ipairs(block) do view[#view + 1] = t end
      for k = after + 1, #self.steps do view[#view + 1] = self.steps[k] end
      local order = {}
      for k, t in ipairs(view) do order[k] = t._idx end
      self.steps, n.order = view, order
      indexRoute(view, r)
      if j0 == i then
        n.hold, n.holdSat = nil, nil
        startStep(n)
      end
      addHistory(n, i, i, "prereq")
      n.history[#n.history][5] = #block
      moved = true
      if not self.preSaid[q] then
        self.preSaid[q] = true
        local names, same = {}, false
        for _, p in ipairs(open) do
          names[#names + 1] = Nav.ChatName(p)
          if Nav.QuestName(p) == Nav.QuestName(q) then same = true end
        end
        if same and #open == 1 then -- a chain under one name (Worgen in the Woods 222 -> 223)
          say(format("%s: the chain's next part waits until this part is turned in", Nav.ChatName(q)))
        else
          say(format("%s waits: %s is turned in first", Nav.ChatName(q), concat(names, ", ")))
        end
      end
      self:SkipSatisfied(false, "prereq")
    end
  end)
  self.inPrereq = false
  if not ok then DR:Error("nav prereq guard", err) end
  return moved
end
end

local function inCombat() return flag(UnitAffectingCombat) end
local function onTaxi() return flag(UnitOnTaxi) end

-- #153: the locals the later parts use (Nav._)
Nav._.inCombat, Nav._.onTaxi = inCombat, onTaxi
