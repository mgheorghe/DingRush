-- DingRush: hub-to-hub transitions scored as blocks of play (new #39), and the hub block's price, catalogue and
-- learned factor. The live router (Router's Replan:LiveBuild) picks a plan's hub: the giver whose block pays best.
local _, DR = ...

local Hubs = {}
DR.Hubs = Hubs

local floor, max, min, format = math.floor, math.max, math.min, string.format
local ipairs, pairs, tostring, type = ipairs, pairs, tostring, type

local K = {
  H_SEC = 5400,        -- the transition's horizon: 1.5 h (the plan itself looks 30 min ahead)
  NEXT_SEC = 300,      -- the walk to the block after this one, paid once per block
  AFTER = 0.5,         -- what the hours past the block pay, of the level's usual rate (another transition comes)
  CHAIN_W = 0.7,       -- a follow-up's XP counts this much (its place and objectives are not looked up)
  CHAIN_MAX = 60,      -- follow-ups looked at a plan
  HYST = 0.15,         -- the held hub stays while within this share of the best score
  HOLD_SEC = 2700,     -- and for this long after it was picked
  CHEAP = 0.6,         -- a quest left where you stand is done first when it pays this share of the hub block's rate
  ALT_YD = 900,        -- "vs": the best block at least this far from the hub (or in another zone)
  AWAY_YD = 300,       -- the hold goes when a plan leaves you this much farther from the hub than you were
  RATE_CAP = 1.5,      -- the leave rule's block rate counts up to this x the level's usual rate
}
Hubs.K = K

local function zoneName(map)
  local info = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map) or nil
  return type(info) == "table" and info.name or nil
end
Hubs.ZoneName = zoneName

local function k(v) -- 27,400 -> "27k", 9,200 -> "9.2k"
  v = tonumber(v) or 0
  if v >= 10000 then return format("%dk", floor(v / 1000 + 0.5)) end
  return format("%.1fk", v / 1000)
end

-- The blocks of play around each giver of `near` (Replan:LiveBuild's candidates), scored once per plan in its coroutine, sliced
-- with env.pause. env = { here, level, later, PD, travel, pause, facts, nearestOf, logQuests, lam, hubYd }. Sets a.block = {xp, sec,
-- n, chain, ready, score, rate} on each giver; -> the givers that head a block, best score first.
function Hubs.Score(near, env)
  local PD, pause, hubYd = env.PD, env.pause, env.hubYd
  local N = DR.Nav
  local member = {}
  for _, c in ipairs(near) do member[c.q] = c end
  -- the chain: a follow-up counts for a block holding all its prerequisites (one of them for "any")
  local opens, nChain = {}, 0
  for _, c in ipairs(env.later or {}) do
    if nChain >= K.CHAIN_MAX then break end
    local needs = c.needs
    if type(needs) == "table" then
      local hit
      for _, p in ipairs(needs.all or {}) do if member[p] then hit = p break end end
      if not hit then for _, p in ipairs(needs.any or {}) do if member[p] then hit = p break end end end
      if hit then
        local xp = N.QuestValueXP and N:QuestValueXP(c.q) or 0
        if (xp or 0) > 0 then
          opens[#opens + 1] = { c = c, xp = xp }
          nChain = nChain + 1
        end
      end
    end
  end
  -- the log's quests ready to hand in: where their turn-in is (nearest to you)
  local ready = {}
  for _, q in ipairs(env.logQuests and env.logQuests() or {}) do
    if N.ObjectivesDone(q) and not N.TurnedIn(q) then
      local f = env.facts(q)
      local t = f and env.nearestOf(f.fb, env.here)
      if t then ready[#ready + 1] = { q = q, t = t, xp = (N.QuestValueXP and N:QuestValueXP(q)) or 0 } end
    end
  end
  pause()
  -- a block: the quests within hubYd of the giver, the follow-ups they open (CHAIN_W of their XP), the log's quests
  -- ready to hand in there, the walk there and NEXT_SEC for the transition after it (paid once a block); its score over
  -- H_SEC (longer than the plan's), the hours past its end at AFTER x lam: (xp + after x max(0, H - sec)) / max(H, sec)
  local lamN = K.AFTER * (env.lam or 0)
  local ranked = {}
  for _, a in ipairs(near) do
    local xp, sec, n, inB = 0, env.travel(env.here, a.g), 0, {}
    for _, c in ipairs(near) do
      local d = PD(a.g, c.g)
      if d and d <= hubYd then
        xp, sec, n = xp + c.val, sec + c.sec, n + 1
        inB[c.q] = true
      end
    end
    local per = n > 0 and (sec / n) or 300
    local nc, nr = 0, 0
    for _, o in ipairs(opens) do
      local ok = true
      for _, p in ipairs(o.c.needs.all or {}) do if not (inB[p] or N.TurnedIn(p)) then ok = false break end end
      if ok and #(o.c.needs.any or {}) > 0 then
        ok = false
        for _, p in ipairs(o.c.needs.any) do if inB[p] then ok = true break end end
      end
      if ok then xp, sec, nc = xp + K.CHAIN_W * o.xp, sec + K.CHAIN_W * per, nc + 1 end
    end
    for _, r in ipairs(ready) do
      local d = PD(a.g, r.t)
      if d and d <= hubYd then xp, sec, nr = xp + r.xp, sec + 20, nr + 1 end
    end
    sec = sec + K.NEXT_SEC
    local H = K.H_SEC
    local score = (xp + lamN * max(0, H - sec)) / max(H, sec)
    a.block = { xp = xp, sec = sec, n = n, chain = nc, ready = nr, score = score, rate = xp / max(1, sec) }
    ranked[#ranked + 1] = a
    pause()
  end
  table.sort(ranked, function(x, y)
    if x.block.score ~= y.block.score then return x.block.score > y.block.score end
    return x.q < y.q
  end)
  return ranked
end

-- The hub held from the plans before (L.hubHold) while within HYST of the best score, so a plan made on the way there
-- does not turn back: that giver, else nil.
function Hubs.Held(L, near, best, env)
  local h = L.hubHold
  local now = GetTime()
  local dh = h and env.here and env.PD(env.here, h)
  -- (it goes after HOLD_SEC, two levels on, or when the plans took you farther from it: they did not go there)
  if h and (now - (h.t or 0) > K.HOLD_SEC or env.level > (h.level or 0) + 1 or env.level < (h.level or 0)
      or (dh and h.d and dh > h.d + K.AWAY_YD)) then
    L.hubHold, h = nil, nil
  end
  if not (h and best and best.block) then return nil end
  local PD, pick = env.PD, nil
  for _, a in ipairs(near) do
    local d = a.block and PD(h, a.g)
    if d and d <= env.hubYd and (not pick or a.block.score > pick.block.score) then pick = a end
  end
  if pick and pick ~= best and pick.block.score >= (1 - K.HYST) * best.block.score then return pick end
  return nil
end

-- Remember the hub a plan picked (kept: its first time stays).
function Hubs.Hold(L, anchor, level, kept, here, PD)
  if not (anchor and anchor.g) then L.hubHold = nil return end
  local h = L.hubHold
  local t = (kept and h and h.t) or GetTime()
  local d = here and PD and PD(here, anchor.g) or nil
  if kept and h and h.d and d then d = min(d, h.d) end
  L.hubHold = { map = anchor.g.map, x = anchor.g.x, y = anchor.g.y, t = t, level = level, d = d }
end

-- Is the hub away from where you stand (a transition: another zone, past reachYd)? true / false.
function Hubs.Away(here, anchor, PD, reachYd)
  if not (here and anchor and anchor.g) then return false end
  local d = PD(here, anchor.g)
  if d and d <= reachYd then return false end
  local zh, za = zoneName(here.map), zoneName(anchor.g.map)
  return not (zh and za and zh == za)
end

-- A quest left where you stand when the hub is elsewhere: done first when it pays at least CHEAP x the hub block's
-- rate (true), left for later when it does not (false). The block's rate counts up to RATE_CAP x the level's usual
-- one (lam: a block of objectives the router times too short must not leave everything else behind).
function Hubs.Cheap(c, anchor, lam)
  local b = anchor and anchor.block
  if not b then return true end
  local rate = b.rate
  if lam and lam > 0 then rate = min(rate, K.RATE_CAP * lam) end
  return (c.val or 0) / max(1, c.sec or 1) >= K.CHEAP * rate
end

-- The decision in words (route.live.transition, /dr why), nil when the plan stays where you are: "leaving Redridge
-- Mountains: 2 cheap quests left (done first); next hub Duskwood block: 7 quests, 2.1 h, 27k XP/h vs Wetlands 22k XP/h"
function Hubs.Text(here, anchor, ranked, cheap, left, PD)
  local b = anchor and anchor.block
  if not b then return nil end
  local hubZone = zoneName(anchor.g.map) or "?"
  local alt
  for _, a in ipairs(ranked or {}) do
    if a ~= anchor and a.block then
      local d = PD(anchor.g, a.g)
      local z = zoneName(a.g.map)
      if (z and z ~= hubZone) or not d or d >= K.ALT_YD then alt = a break end
    end
  end
  local s = format("leaving %s: %d cheap quest%s left (done first)", zoneName(here.map) or "here", cheap,
    cheap == 1 and "" or "s")
  if left > 0 then s = s .. format(", %d left for later", left) end
  local nq = b.n + b.chain + b.ready
  s = s .. format("; next hub %s block: %d quest%s, %.1f h, %s XP/h", hubZone, nq, nq == 1 and "" or "s", b.sec / 3600,
    k(b.rate * 3600))
  if alt then
    local az = zoneName(alt.g.map) or "?"
    s = s .. format(" vs %s%s %s XP/h", az, az == hubZone and " (elsewhere)" or "", k(alt.block.rate * 3600))
  end
  return s
end

-- The hub block priced for the character in front of it, from the "hubs" plugin (Plugins:Hubs, API 2; docs/ALGORITHM.md 6.2).
local MODEL = DR.Model
-- #261: GREY, REF_CLASS, RUN and KILL_SHARE are Model.K's (one entry each; a copy here would not follow a set)
K.LEARN_N, K.LEARN_LO, K.LEARN_HI, K.LEARN_MAX = 3, 0.5, 2, 20

local function dbGet(db, id, field)
  local D = DR.Data.DB(db)
  if not (type(D) == "table" and D.Get and id) then return nil end
  local ok, v = pcall(D.Get, id, field)
  return ok and v or nil
end
local function tlist(v) return type(v) == "table" and v or nil end

-- A quest's XP level and base XP: Questie's QuestXP (as Nav:QuestValueXP), else its level from QuestDB and no base.
local function questXPInfo(q)
  local QL = _G.QuestieLoader
  local ok, QX = pcall(function() return QL and QL.ImportModule and QL:ImportModule("QuestXP") end)
  local e = ok and type(QX) == "table" and type(QX.db) == "table" and QX.db[q]
  if type(e) == "table" and tonumber(e[2]) then return tonumber(e[1]) or 0, tonumber(e[2]) end
  local ql = tonumber(dbGet("QuestDB", q, "questLevel"))
  return ql or 0, nil
end
Hubs.QuestXPInfo = questXPInfo

-- The NPCs a quest's objectives name (kill, an item's droppers, a kill credit): {[npc] = true}.
local function ownNpcs(q)
  local own = {}
  local objs = dbGet("QuestDB", q, "objectives")
  if type(objs) ~= "table" then return own end
  for _, e in pairs(tlist(objs[1]) or {}) do
    if type(e) == "table" and type(e[1]) == "number" then own[e[1]] = true end
  end
  for _, e in pairs(tlist(objs[3]) or {}) do
    local item = type(e) == "table" and e[1]
    if type(item) == "number" then
      for _, npc in pairs(tlist(dbGet("ItemDB", item, "npcDrops")) or {}) do
        if type(npc) == "number" then own[npc] = true end
      end
    end
  end
  for _, e in pairs(tlist(objs[5]) or {}) do
    if type(e) == "table" and type(e[1]) == "table" then
      for _, npc in pairs(e[1]) do if type(npc) == "number" then own[npc] = true end end
    end
  end
  return own
end

-- The facts of a block read once (the facades are not asked again while the catalogue is the same): its quests' XP
-- level and base XP, its kill buckets' NPC levels and ranks, the NPCs each quest's objectives name (a fact the block
-- carries wins: b.qx, b.npc, b.own of a live-built block or of tools/hubs.py --fixture), then Model.Prep.
local prepOf = setmetatable({}, { __mode = "k" })
function Hubs.Reset() prepOf = setmetatable({}, { __mode = "k" }) end
local function prep(b)
  local p = prepOf[b]
  if p then return p end
  local COST = DR.Replan and DR.Replan.COST
  local F = { qx = {}, npc = {}, own = {} }
  for _, id in ipairs(b.q or {}) do
    local e = b.qx and b.qx[id]
    if e then F.qx[id] = e else F.qx[id] = { questXPInfo(id) } end
    F.own[id] = (b.own and b.own[id]) or ownNpcs(id)
  end
  for _, e in ipairs(b.k or {}) do
    local npc = e[1]
    if b.npc and b.npc[npc] then
      F.npc[npc] = b.npc[npc]
    elseif COST and COST.Mob then
      local lo, hi, elite = COST.Mob(npc)
      if lo then F.npc[npc] = { lo, hi, elite and true or false } end
    end
  end
  p = MODEL.Prep(b, F)
  prepOf[b] = p
  return p
end
Hubs.Prep = prep

-- What is left of block b for a state, priced: T (seconds), X (XP), and {n = quests left, walk, fix, kill, sd}.
-- st = { level, class, party, speed, run, fix (kill factor: COST.KillF() / Model.K.WALK once measured, else 1), learned, done =
-- function(q), all, opt (false: no opt rule), world }
function Hubs.Price(b, st)
  -- kt: the kill visits' seconds for the block's reference, re-priced for you. A quest done, grey at L or in `opt` above L takes
  -- out the yards of the actions it alone is on, its share of the fixed seconds and of each kill bucket.
  local p = prep(b)
  local cls = st.class
  if not cls then
    local _, c = UnitClass("player")
    cls = (DR.Plain and DR.Plain(c)) or c or MODEL.K.REF_CLASS
  end
  local learned = st.learned
  if learned == nil then learned = b.id and Hubs.Learned(b.id) or 1 end
  -- The one model's block price (new #75: Model.Block holds it, and tools/model.py prices the same blocks with it):
  --   T = yd_left / speed + fix_left + kt_left x (KILL_SHARE x kill(L, class, party) / kill(ref) x Fix
  --       + 1 - KILL_SHARE) x learned(b);   X = sum questXP(q, L) + sum kills_left x MobXP(L, mob level)
  return MODEL.Block(b, p, st, cls, learned)
end

---------------------------------------------------------------- the catalogue
local cat = {}
function Hubs.Load()
  if cat.tried then return end
  cat.tried = true
  local A = C_AddOns
  if not (A and A.GetAddOnInfo and A.LoadAddOn) then return end
  local ok, name = pcall(A.GetAddOnInfo, "DingRush_Hubs")
  if ok and name and not (A.IsAddOnLoaded and A.IsAddOnLoaded("DingRush_Hubs")) then
    DR.Perf.Load(A.LoadAddOn, "DingRush_Hubs")
  end
end
-- The faction's blocks {[id] = b}, par (k XP/h by level) and run speed, with byLevel[L] = {ids whose band holds L}; nil without a
-- hubs plugin or with Hubs.noPlugin. A block's ID hashes its content (tools/hubs.py content_key), so its learned factor survives
-- rebuilds; c.build is the build ID every file carries; b.uv lists unverified quests, b.qf each estimated objective's seconds.
function Hubs.Catalogue(faction)
  local PL = DR.Plugins
  if Hubs.noPlugin or not (PL and PL.Hubs) then return nil end
  Hubs.Load()
  if cat.faction == faction and cat.gen == PL.gen then return cat.c end
  local blocks, par, run = PL:Hubs(faction)
  local c
  if blocks then
    c = { blocks = blocks, par = par, run = run or MODEL.K.RUN, byLevel = {}, faction = faction, build = nil }
    local build, mixed
    for _, p in ipairs(PL.List and PL:List("hubs") or {}) do
      if p.faction == faction then
        local v = tonumber(p.build)
        if build and v ~= build then mixed = true end
        build = build or v
        if not v then mixed = true end
      end
    end
    if not mixed then c.build = build end
    for id, b in pairs(blocks) do
      b.id = b.id or id
      b.run = b.run or c.run
      local band = b.band or {}
      for L = tonumber(band[1]) or 1, tonumber(band[2]) or tonumber(band[1]) or 1 do
        local row = c.byLevel[L] or {}
        c.byLevel[L] = row
        row[#row + 1] = id
      end
    end
    for _, row in pairs(c.byLevel) do table.sort(row) end
  end
  cat.faction, cat.gen, cat.c = faction, PL.gen, c
  Hubs.Reset()
  return c
end
function Hubs.Forget() cat = {}; Hubs.Reset() end
-- The build ID of the faction's catalogue (new #79), nil without one.
function Hubs.BuildID(faction)
  local c = Hubs.Catalogue(faction)
  return c and c.build or nil
end

-- Is id a block of the player's faction catalogue? -> the catalogue's own id, else nil. A step's hub carries the id as a string
-- (Plan.TagHubs), so the match is on tostring; the set is cached per catalogue table.
local hasCache = { c = nil, set = nil }
function Hubs.Has(id, faction)
  if id == nil then return nil end
  faction = faction or ((UnitFactionGroup and UnitFactionGroup("player") == "Horde") and "Horde" or "Alliance")
  local c = Hubs.Catalogue(faction)
  if type(c) ~= "table" or type(c.blocks) ~= "table" then return nil end
  if hasCache.c ~= c then
    local set = {}
    for k, b in pairs(c.blocks) do
      local bid = type(b) == "table" and b.id or k
      if bid ~= nil then set[tostring(bid)] = bid end
    end
    hasCache.c, hasCache.set = c, set
  end
  return hasCache.set[tostring(id)]
end
local function learnStore()
  if type(DingRushDB) ~= "table" then return nil end
  if type(DingRushDB.hubLearn) ~= "table" then DingRushDB.hubLearn = {} end
  return DingRushDB.hubLearn
end
-- learned(b) = e^(m x n / (n + LEARN_N)), m the mean log of actual over priced seconds of the blocks played to their
-- end, bounded LEARN_LO to LEARN_HI, account-wide (DingRushDB.hubLearn): the factor table's "stage" factor
-- (Model.FACTORS.stage, Model.Shrink, Model.Learn). The plan's stays feed it; Hubs.Price reads what a save holds.
function Hubs.Learned(id)
  local s = id and learnStore()
  local e = s and s[id]
  if not e then return 1 end
  return MODEL.Shrink(e.n, e.m, K.LEARN_N, K.LEARN_LO, K.LEARN_HI)
end
-- A block played to its end: its actual seconds against the seconds it was priced at. -> true when kept
function Hubs.Learn(id, actual, priced)
  actual, priced = tonumber(actual), tonumber(priced)
  local s = id and learnStore()
  if not (s and actual and priced and actual > 0 and priced > 0) then return false end
  local e = s[id] or { n = 0, m = 0 }
  s[id] = e
  return MODEL.Learn(e, actual, priced, K.LEARN_MAX)
end
