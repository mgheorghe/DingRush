-- PlanSearch, part 3/4 (#153): the re-time (new #83) of a plan on its own numbers, the arithmetic the repair prices with.
local _, DR = ...
local NO_LIST = {} -- #635: read in place of a nil list (no table a loop)
local PS = DR.PlanSearch
local floor, max, min = math.floor, math.max, math.min
local ipairs, pairs, type, tonumber, sort = ipairs, pairs, type, tonumber, table.sort
-- the earlier parts' locals (PS._)
local stats, XP, addXP, xpBetween, model = PS._.stats, PS._.XP, PS._.addXP, PS._.xpBetween, PS._.model
local lack, NOUP = PS.Lack, {} -- (#553: the search's missing-ability factor; c.up is copied on write, never changed)
-- #562: a party AoE stage (tools/atlas_aoe.py), all ESTIMATEs until played
PS.K.aoeKills = 480    -- the party's kills an hour at a spot it holds alone (two mages' pulls)
PS.K.aoeRespawn = 300  -- a spot's respawn (s) when its data names none
PS.K.aoeCrowd = 0.5    -- a spot's time lost to other parties: x (1 + this / cap), x raceCrowd under the race
PS.K.aoeForm = 600     -- forming the party (a mage, a healer) at the spot

-- #593/#602: a forced grind's camp from a zone with none at L -> camp, zone: of fewest seconds (leg there, grind to `to`,
-- leg on to dest), else (no spot) most XP a second of the zones played, else any; else a mob a level below (npc 0).
function PS.CampAway(P, st, L, to, dest)
  local zs = {}
  for z in pairs(P.camps or NOUP) do zs[#zs + 1] = z end
  sort(zs, function(a, b) return tostring(a) < tostring(b) end) -- (the same pick on every run)
  to = to or (floor(L) + 1)
  local pc, pz, ps
  for _, z in ipairs(zs) do
    local c = PS.CampOf(P, z, L)
    local g = c and c[4] and PS.GrindSec(P, L, to, c)
    if g and (not ps or g < ps) then -- (no leg asked for a camp whose grind alone costs more than the best)
      local l1, u1 = PS.CampLeg(P, st, c)
      local l2 = not u1 and dest and PS.Leg(P, st, c[4], c[5], c[6], dest.en, dest.ea, dest.ef)
      local s = not u1 and (not dest or l2) and g + l1 + (l2 or 0)
      if s and (not ps or s < ps) then pc, pz, ps = c, z, s end
    end
  end
  if pc then return pc, pz end
  local M = model()
  for pass = 1, 2 do
    local bc, bz, br
    for _, z in ipairs(zs) do
      local c = (pass == 2 or st.fz[z]) and PS.CampOf(P, z, L)
      if c then
        local s1, _, x1 = M.Grind(floor(L), c[2], c[3] == 1 or c[3] == true, P.class, 1)
        local r = (s1 and s1 > 0) and x1 / s1 or 0
        if not br or r > br then bc, bz, br = c, z, r end
      end
    end
    if bc then return bc, bz end
  end
  return { 0, max(1, floor(L) - 1), 0 }, st.zone
end

-- #611: the leg from where state st stands to camp c's spot (c[4], anchors c[5], flight masters c[6]: the problem's
-- camps carry them, tools/atlas_problem.py) -> seconds, or 0 and true when the camp has no spot (old data: unpriced,
-- never a made-up price)
function PS.CampLeg(P, st, c)
  if not (c and c[4]) then return 0, true end
  local sec = PS.Leg(P, st, st.pt, st.ea, st.ef, c[4], c[5], c[6])
  if not sec then return 0, true end
  return sec
end

-- #562: AoE stage a (o.aoe: ml, n spawns, rsp, cap, hi) from whole level Li to its hi: seconds, your XP (nil: no XP).
-- Kills an hour: the party's throughput or the spot's respawn, the lower; your share of a kill at Model.Party's 5.
-- PS.Crowd(P): the race objective's crowd factor for the problem's class and talent tree (P.tree; #598), the global without one
function PS.Crowd(P) return DR.SpecTraits.RaceCrowd(P.class, P.tree) end
-- race: true (the spec's crowd) or the crowd factor itself (the re-time's c.race); class, tree: the spec (#598)
function PS.AoeStage(a, Li, race, class, tree)
  local M, K = model(), PS.K
  local ST = DR.SpecTraits
  local crowd = type(race) == "number" and race or ST.RaceCrowd(class, tree)
  local kph = min(ST.AoeKills(class, tree), (tonumber(a.n) or 0) * 3600 / max(60, tonumber(a.rsp) or K.aoeRespawn))
  local _, _, xf = M.Party(1, 0, 1, 5)
  local sec, X = 0, 0
  for l = floor(Li), min(60, tonumber(a.hi) or 60) - 1 do
    local x1 = M.MobXP(l, tonumber(a.ml) or l, false) * xf
    if not (x1 > 0 and kph > 0) then break end -- (grey: the stage ends where its mobs pay nothing)
    sec, X = sec + XP[l] / (kph * x1) * 3600, X + XP[l]
  end
  if X <= 0 then return nil end
  return sec * (1 + K.aoeCrowd * (race and crowd or 1) / max(1, tonumber(a.cap) or 1)) + K.aoeForm, X
end
-- The re-time (V6 C2a, DESIGN-V6 5.3): the game re-times a plan as arithmetic on its own numbers (no data facade, no travel
-- query), each action priced again at the level you reach it with; from a milestone at the plan's own XP it is PS.Replay's
-- number to the rounding. Nothing is kept in R (saved with the plan): the memos live in META.
PS.META = setmetatable({}, { __mode = "k" })

-- #592: quest XP still behind its late gate when the stage ends (o.lq: { gate, xp, quest }, P.lateSlack) waits in
-- st.lz[zone] for a stage of the zone that reaches it, where the plan hands it in (tools/atlas_stays.py late_quests).
-- held: o's crumbs counted before (skipped). -> the stage's XP; on the step: lq, the waiting quests it counts
function PS.LateXP(P, st, o, X, step, held)
  local pend, lq, slack = st.lz and st.lz[o.zone], o.lq, (P.lateSlack or 0) + 1e-6
  if not pend and not held then -- (the usual: nothing waits and the stage's end reaches every gate; lq by gate)
    if not lq then return X end
    if not o._lqx then
      local x = 0
      for _, e in ipairs(lq) do x = x + e[2] end
      o._lqx = x
    end
    if lq[#lq][1] <= addXP(st.L, X - o._lqx) + slack then return X end
  end
  local all, took, left = {}, nil, nil
  for _, e in ipairs(pend or NO_LIST) do all[#all + 1] = { e[1], e[2], e[3], true } end
  for _, e in ipairs(lq or NO_LIST) do
    if not (held and held[e[3]]) then
      all[#all + 1] = e
      X = X - e[2]
    end
  end
  sort(all, function(a, b) return a[1] < b[1] or (a[1] == b[1] and a[3] < b[3]) end)
  for _, e in ipairs(all) do
    if not left and e[1] <= addXP(st.L, X) + slack then
      X = X + e[2]
      if e[4] then
        took = took or {}
        took[#took + 1] = e[3]
      end
    else
      left = left or {}
      left[#left + 1] = { e[1], e[2], e[3] }
    end
  end
  local lz = {} -- (a new table: copied states share the old one)
  for z, v in pairs(st.lz or NO_LIST) do lz[z] = v end
  lz[o.zone] = left
  st.lz = next(lz) and lz or nil
  step.lq = took
  return X
end

-- #658: a stay left (a stage of another zone; a dungeon's or an AoE's stay begins or ends: stays_of) hands in its
-- zone's waiting quests its leave reaches (L, the next stage's level before a top-up, + lateSlack: late_quests); the
-- next stage's row carries the XP (the re-time reads it). -> X; on the step: pq, the quests
local function leaveXP(P, st, o, X, step, L)
  local z = st.sz
  local pend = st.lz and st.lz[z]
  if not pend or (z == o.zone and not (o.dungeon or o.aoe or st.sa)) then return X end
  local lim, took, left = L + (P.lateSlack or 0) + 1e-6, nil, nil
  for _, e in ipairs(pend) do -- (sorted by gate)
    if not left and e[1] <= lim then
      X = X + e[2]
      took = took or {}
      took[#took + 1] = e[3]
    else
      left = left or {}
      left[#left + 1] = e
    end
  end
  if not took then return X end
  local lz = {}
  for k, v in pairs(st.lz) do lz[k] = v end
  lz[z] = left
  st.lz = next(lz) and lz or nil
  step.pq = took
  return X
end

-- #658: a folded breadcrumb (o.cx: { crumb, xp }) counts on the first stage that needs it, where add_crumbs hands it
-- in. -> X; the crumbs counted before (a set, or nil); on the step: cq, the crumbs counted
local function crumbXP(st, o, X, step)
  local held, took
  for _, c in ipairs(o.cx) do
    if st.up["c:" .. c[1]] then
      held = held or {}
      held[c[1]] = true
    else
      st.up["c:" .. c[1]] = true
      X = X + c[2]
      took = took or {}
      took[#took + 1] = c[1]
    end
  end
  step.cq = took
  return X, held
end

-- #592, #658: a stage's quest XP where the plan hands it in: the stay left's, the crumbs', the late gate's. L: the level
-- before a top-up. -> X; on the step: lx, the XP over o.xq (SeqOf's row)
function PS.StayXP(P, st, o, X, step, L)
  local X0 = X
  if st.sz and st.lz then X = leaveXP(P, st, o, X, step, L) end
  if not (o.dungeon or o.aoe) then
    local held
    if o.cx then X, held = crumbXP(st, o, X, step) end
    if o.lq or st.lz then X = PS.LateXP(P, st, o, X, step, held) end
  end
  st.sz, st.sa = not o.dungeon and o.zone or nil, o.aoe and true or nil
  step.lx = X ~= X0 and X - X0 or nil
  return X
end

-- PS.SeqOf(P, steps) -> seq, edge: a plan's steps as the record the game holds, one entry an action (fields: tools/atlas.py
--   plan_record): a stage {k = "stage", zone, lo, hi, yd, fix, xq, kb, tc, b, tr, dg, teach} with its edge {walk, boat, fly,
--   hearth, top, mt}; a grind {k = "grind", zone, at, to, ml, e, forced, tail}, no edge.
function PS.SeqOf(P, steps)
  local seq, edge = {}, {}
  for j, s in ipairs(steps or NO_LIST) do
    if s.k == "opt" then
      local o = P.opts[s.o]
      local kb = {}
      for _, k in ipairs(o.k or NO_LIST) do kb[#kb + 1] = { k[1], (k[2] == 1 or k[2] == true) and 1 or 0, k[3] or 0 } end
      local a = { k = "stage", zone = o.zone, lo = o.lo, lw = o.lw, hi = o.hi, yd = o.yd or 0, fix = o.fix or 0,
        xq = (o.xq or 0) + (s.lx or 0), kb = kb, b = s.bind and true or nil, tr = s.tr and true or nil } -- (lx: #592)
      if s.top then a.tc = { s.topMl, s.topE } end
      local d = o.dungeon
      if d then
        a.dg = { code = d.code, key = d.key, lo = d.lo, hi = d.hi, clear = d.clear, quests = d.quests, qsec = d.qsec,
          talk = d.talk, walk = d.walk, pin = d.pin, es = d.es, inside = d.inside, swim = d.swim, risk = d.risk,
          trip = d.trip, cap = d.cap, plv = d.plv, need = d.need }
      end
      a.aoe = o.aoe -- (#562: a party AoE stage's facts)
      a.teach = o.teach -- (#553: the abilities this stage's class quests teach)
      seq[j] = a
      edge[j] = { walk = s.foot or 0, boat = s.boat or 0, fly = s.fly or 0, hearth = (s.hearth or 0) > 0,
        top = s.top or 0, mt = s.mt, mv = s.mv }
    else
      seq[j] = { k = "grind", zone = s.zone, at = s.at, to = s.to, ml = s.ml, e = s.ce, forced = s.forced,
        tail = s.tail, mv = s.mv, zl = s.zl } -- (#799: zl, its quest line {qs, kb, yd, fix, xq})
    end
  end
  return seq, edge
end

local function metaOf(R)
  local m = PS.META[R]
  if m and m.seq == R.seq and m.e == R.e then return m end
  m = { seq = R.seq, e = R.e, list = {}, memo = {}, gmemo = {}, tailCamp = {} }
  for _, a in ipairs(R.seq or NO_LIST) do
    if type(a) == "table" and (a.k == "stage" or a.k == "grind") then m.list[#m.list + 1] = a end
  end
  m.D = PS.Draws(R.e, PS.K.draws, PS.K.seed) -- (the switching rule's paired draws)
  m.M = PS.Moments(R.e) -- #266: the expected value of each kind's factor (m.w) and its variance, no seed
  m.w = m.M.w
  -- the forced grind's camps by level (the plan's own)
  for _, a in ipairs(m.list) do
    if a.k == "grind" and a.tail and a.ml then m.tailCamp[floor(tonumber(a.at) or 0)] = { a.ml, a.e, a.mv } end
  end
  PS.META[R] = m
  return m
end
PS.RetimeMeta = metaOf

-- A stage's seconds by kind and XP at level L, memoised per context and level; the kill XP apart (XP food's share). xq on a
-- dungeon's or an AoE's: quests handed in on the way (leaveXP). c.mlv: the level you ride from; c.aid: First Aid from it.
-- First Aid's and the potions' (#554, c.pot) rest on one kill at level l: the kill cycle's factor
local function restF(c, l, ml, e)
  local M, r = model(), 1
  if c.aid and l >= c.aid then r = M.RestF(l, ml, e, c.cls) end
  if c.pot and l >= c.pot.from then r = r * M.PotionF(l, ml, e, c.cls, c.pot) end
  return r
end
local function stagePrice(c, a, L)
  local cx, cls, party, f = c.cx, c.cls, c.party, c.f
  local Li = floor(L)
  local mounted = L >= (c.mlv or PS.K.mountLevel)
  local key = Li * 2 + (mounted and 1 or 0)
  local mm = cx[a]
  if not mm then mm = {}; cx[a] = mm end
  local hit = mm[key]
  if hit then return hit[1], hit[2], hit[3], hit[4], hit[5] end
  local M = model()
  local walk, kill, fix, X, KX
  if a.dg then
    local T, V = M.Dungeon(Li, a.dg, PS.DungeonSt(c.dg, a.dg, Li))
    walk, kill, fix, X, KX = 0, 0, T or 0, (V or 0) + (tonumber(a.xq) or 0), 0
  elseif a.aoe then -- #562
    local T, V = PS.AoeStage(a.aoe, Li, c.race, c.cls, c.tree)
    walk, kill, fix, X, KX = 0, 0, T or 0, (V or 0) + (tonumber(a.xq) or 0), 0
  else
    local speed = PS.K.run * (mounted and PS.K.mountF or PS.FootF(c.cls, c.tree, Li, true)) -- (#598)
    walk = (tonumber(a.yd) or 0) / speed
    kill = 0
    local kx, xf = 0, 1
    if party then
      local _, _, x = M.Party(1, 0, 1, M.PartyOf(party))
      xf = x
    end
    local mate = c.mate and PS.MateAt(c.mate, Li)
    local rm = not mate and PS.DeathRate(cls, c.tree) -- #587: as priceOpt
    for _, k in ipairs(a.kb or NO_LIST) do
      local ml, e, n = k[1], k[2] == 1 or k[2] == true, k[3] or 0
      local s1, pd = M.Loop(Li, ml, e, cls, party, f)
      s1 = s1 * restF(c, Li, ml, e) + (rm and (pd or 0) * rm or 0)
      local x1 = M.MobXP(Li, ml, e)
      if mate then -- #215: the duo's kill and your share
        local sf
        sf, x1 = M.DuoKill(Li, ml, e, cls, mate)
        s1 = s1 * sf
      end
      kill = kill + n * s1
      kx = kx + n * x1
    end
    if c.race then kill = kill * c.race end -- #481: a launch's crowd from the first hour
    fix = tonumber(a.fix) or 0
    KX = kx * xf
    X = (tonumber(a.xq) or 0) + KX
  end
  mm[key] = { walk, kill, fix, X, KX }
  return walk, kill, fix, X, KX
end

-- #265: a stage's kill seconds at level L split as a recording sees them (Model.LoopParts): the fight and the walk
-- between mobs; the rest is rest and loot. Not memoised: the plan's build asks once.
local function stageKillParts(c, a, L)
  if a.dg or a.aoe then return 0, 0 end
  local M = model()
  local Li = floor(L)
  local mate = c.mate and PS.MateAt(c.mate, Li)
  local kf, kw = 0, 0
  for _, k in ipairs(a.kb or NO_LIST) do
    local ml, e, n = k[1], k[2] == 1 or k[2] == true, k[3] or 0
    local s1 = M.Loop(Li, ml, e, c.cls, c.party, c.f) * restF(c, Li, ml, e)
    if mate then s1 = s1 * (M.DuoKill(Li, ml, e, c.cls, mate)) end
    local p, pf, pw = M.LoopParts(Li, ml, e, c.cls, c.party, c.f)
    if p > 0 then kf, kw = kf + n * s1 * pf / p, kw + n * s1 * pw / p end
  end
  if c.race then return kf * c.race, kw * c.race end -- (#481)
  return kf, kw
end

-- A grind from level a to b at a camp of mob level ml (elite e), memoised per context, camp and level -> s or nil.
-- new #88's tools: First Aid's kill cycle from c.aid, XP food's kill XP from c.food.from (the food's seconds: the caller's).
local function grindAt(c, a, b, ml, e)
  local M = model()
  local gx, cls, party, f, spec, pf = c.gx, c.cls, c.party, c.f, c.spec, c.pf
  local el = e == 1 or e == true
  local row = gx[ml]
  if not row then row = {}; gx[ml] = row end
  local food = c.food
  local sec, L = 0, a
  local gf, gw = c.P and 0 or nil, c.P and 0 or nil -- #265: the fight and walk parts, when asked
  while L < b - 1e-9 and L < 60 do
    local l = floor(L)
    local upto = min(b, l + 1)
    local key = l * 2 + (el and 1 or 0)
    local r = row[key]
    if r == nil then
      local s1, _, x1 = M.Grind(l, ml, el, cls, party or 1, f, spec, pf)
      if s1 and c.mate then -- #215: the duo grinds together
        local sf, xd = M.DuoKill(l, ml, el, cls, PS.MateAt(c.mate, l))
        s1, x1 = s1 * sf, xd
      end
      if s1 then s1 = s1 * restF(c, l, ml, el) end
      if x1 and food and l >= food.from then x1 = x1 * (1 + food.pct) end
      if s1 and c.race then s1 = s1 * c.race end -- (#481)
      if x1 and c.bagK and l >= c.bag.from then x1 = x1 * (1 + c.bag.pct) end -- #485: the bag on kill XP
      r = (x1 and x1 > 0 and s1) and { s1, x1 } or false
      row[key] = r
    end
    if not r then return nil end
    local piece = (upto - L) * XP[l] / r[2] * r[1]
    sec = sec + piece
    if gf then
      local p, pf, pw = M.LoopParts(l, ml, el, cls, party or 1, f)
      if p > 0 then gf, gw = gf + piece * pf / p, gw + piece * pw / p end
    end
    L = upto
  end
  return sec, gf, gw
end

-- The seconds of a leg's record e at level L (on foot scaled to your speed then, boat, flight, the Hearthstone's cast);
-- 0 without one. mlv: the level you ride from (PS.K.mountLevel; new #88's mount tool moves it).
local function legSec(e, L, mlv)
  local K = PS.K
  local sec = 0
  if type(e) == "table" then
    local wk = tonumber(e.walk) or 0
    local mt = L >= (mlv or K.mountLevel)
    if (e.mt and true or false) ~= mt then wk = wk * (e.mt and K.mountF or 1) / (mt and K.mountF or 1) end
    sec = wk + (tonumber(e.boat) or 0) + (tonumber(e.fly) or 0) + (e.hearth and K.hearthSec or 0)
  end
  return sec
end
PS.LegSec = legSec
-- #265: a leg's flight and boat seconds (legSec's rest is on foot, mounted, or the Hearthstone's cast).
local function legFlyBoat(e)
  if type(e) ~= "table" then return 0, 0 end
  return tonumber(e.fly) or 0, tonumber(e.boat) or 0
end
-- #265: add the parts of what was just played to c.P (when c.parts asks for them)
local function addParts(c, kf, kw, gf, gw, fl, bt)
  local P = c.P
  if not P then return end
  P.kf, P.kw = P.kf + (kf or 0), P.kw + (kw or 0)
  P.gf, P.gw = P.gf + (gf or 0), P.gw + (gw or 0)
  P.fl, P.bt = P.fl + (fl or 0), P.bt + (bt or 0)
end

-- new #88: the XP food eaten for an action of t seconds with kx kill XP: a food each food.dur s when the kill XP it adds
-- is worth more than food.cost at the action's own seconds an XP -> the foods (a fraction), 0 when none is eaten.
local function foodFor(food, t, kx, X)
  if not food or t <= 0 or kx <= 0 or X <= 0 then return 0 end
  local n = t / food.dur
  if food.pct * kx * t / X <= n * food.cost then return 0 end
  return n
end

-- the food eaten for a grind of g seconds from level a to b (the share of it at or past food.from)
local function eatGrind(c, g, a, b)
  local bag = c.bagK and c.bag -- #485: the bag's setup over a grind it boosts
  if bag and b > bag.from and g > 0 then
    c.S.fixed = c.S.fixed + g * (b - max(a, bag.from)) / max(1e-9, b - a) * bag.setup / bag.dur
  end
  local food = c.food
  if not food or b <= food.from or g <= 0 then return end
  local n = g * (b - max(a, food.from)) / max(1e-9, b - a) / food.dur
  c.S.fixed, c.foods = c.S.fixed + n * food.eat, (c.foods or 0) + n
end

-- #553: marks up plus the abilities in list taught (a new table: contexts copied for the repair's beam share up)
local function learned(up, list)
  local u = {}
  for k, v in pairs(up) do u[k] = v end
  for _, id in ipairs(list) do u["t:" .. id] = true end
  return u
end
-- #553: a grind's seconds (and its parts) from level L while an ability the plan teaches is missing (PS.Lack)
local function lacking(c, L, g, gf, gw)
  local f = lack(c, c, L)
  return g * f, gf and gf * f, gw and gw * f
end

-- One action played on context c (PS.Retime's and the repair's arithmetic): e the record of the leg to it, noLeg true
-- for none, sh the share of it left (0..1), strict the tool's rule. -> true when it was played (c changed).
local function act(c, a, e, noLeg, sh, strict)
  local K = PS.K
  local S, L = c.S, c.L
  if sh <= 0 then return false end
  if a.k == "grind" then
    local to = min(60, tonumber(a.to) or (floor(L) + 1))
    if to > L + 1e-9 then
      local g, gf, gw = grindAt(c, L, to, tonumber(a.ml) or max(1, floor(L) - 1), a.e)
      if g then
        -- #593: a grind moved to a camp of another zone (mv: the search's change of zone)
        if a.mv then
          if not noLeg then S.travel = S.travel + (tonumber(a.mv) or 0) end
          c.zone = a.zone
        end
        if a.zl then -- #799: its quest line first, re-priced as a stage, then the camp for what is left
          local walk, kill, fix, X = stagePrice(c, a.zl, L)
          local lf = c.teach and lack(c, c, L) or 1
          if c.P then
            local kf, kw = stageKillParts(c, a.zl, L)
            addParts(c, kf * lf, kw * lf, 0, 0, 0, 0)
          end
          S.travel, S.kill, S.fixed = S.travel + walk, S.kill + kill * lf, S.fixed + fix
          L = addXP(L, X)
          c.L = L
          if to <= L + 1e-9 then return true end
          g, gf, gw = grindAt(c, L, to, tonumber(a.ml) or max(1, floor(L) - 1), a.e)
        end
        if c.teach then g, gf, gw = lacking(c, L, g, gf, gw) end
        eatGrind(c, g, L, to)
        S.grind, c.L = S.grind + g, to
        if c.P then addParts(c, 0, 0, gf, gw, 0, 0) end
        return true
      end
    end
    return false
  end
  local lo, hi = PS.Lo(a), tonumber(a.hi) or 60
  local top = K.topUp
  if not (L <= hi + K.late and not (strict and lo - L > top + 1e-9)) then return false end
  if not noLeg then
    local sec = legSec(e, L, c.mlv)
    sec = sec + (tonumber(e and e.mv) or 0) -- (#593: a top-up's detour to a camp of a third zone)
    S.travel = S.travel + sec
    if c.P then
      local fl, bt = legFlyBoat(e)
      addParts(c, 0, 0, 0, 0, fl, bt)
    end
  end
  -- #811: a part-done stage tops up to its first level too, else its rest is priced below it until the ding
  if L < lo - 1e-9 then
    local tc = a.tc
    local g, gf, gw = grindAt(c, L, lo, tc and tonumber(tc[1]) or max(1, floor(L) - 1), tc and tc[2] or 0)
    if g then
      if c.teach then g, gf, gw = lacking(c, L, g, gf, gw) end
      eatGrind(c, g, L, lo)
      S.grind, L = S.grind + g, lo
      if c.P then addParts(c, 0, 0, gf, gw, 0, 0) end
    end
  end
  local walk, kill, fix, X, KX = stagePrice(c, a, L)
  local lf = c.teach and lack(c, c, L) or 1
  kill = kill * lf
  if c.P then
    local kf, kw = stageKillParts(c, a, L)
    addParts(c, kf * sh * lf, kw * sh * lf, 0, 0, 0, 0)
  end
  local bag, bx = c.bag, 0
  if bag and L >= bag.from and X > 0 then -- #485: set up only on a stage whose XP pays its share of the setup
    bx = (bag.kills and X or X - KX) * bag.pct
    if bx / X > bag.setup / bag.dur then S.fixed = S.fixed + (walk + kill + fix) * sh * bag.setup / bag.dur
    else bx = 0 end
  end
  local food = c.food
  if food and L >= food.from then
    local n = foodFor(food, (walk + kill + fix) * sh, KX * sh, X * sh)
    if n > 0 then
      X = X + KX * food.pct
      S.fixed, c.foods = S.fixed + n * food.eat, (c.foods or 0) + n
    end
  end
  S.travel = S.travel + walk * sh
  S.kill = S.kill + kill * sh
  S.fixed = S.fixed + fix * sh
  L = addXP(L, (X + bx) * sh)
  if a.b and sh >= 1 then S.fixed = S.fixed + K.bindSec end
  if a.tr and sh >= 1 then S.fixed = S.fixed + K.trainSec end
  if a.teach and c.teach then c.up = learned(c.up, a.teach) end
  c.zone, c.L = a.zone, L
  return true
end

-- The forced grind to the goal on context c, level by level, at the plan's own camps (PS.Replay's finish).
local function finishAt(c, m)
  local guard = 0
  while c.L < 60 - 1e-9 and guard < 80 do
    guard = guard + 1
    local l = floor(c.L)
    local tc = m.tailCamp[l]
    local to = min(60, l + 1)
    local g, gf, gw
    if tc then
      g, gf, gw = grindAt(c, c.L, to, tonumber(tc[1]) or max(1, l - 1), tc[2] or 0)
      if g and tc[3] then c.S.travel = c.S.travel + (tonumber(tc[3]) or 0) end -- (#593: its move to another zone)
    end
    -- (a level the plan never ground at: a mob a level below you, the price of a camp at your level)
    if not g then g, gf, gw = grindAt(c, c.L, to, max(1, l - 1), 0) end
    if not g then break end
    if c.teach then g, gf, gw = lacking(c, c.L, g, gf, gw) end
    eatGrind(c, g, c.L, to)
    c.S.grind, c.L = c.S.grind + g, to
    if c.P then addParts(c, 0, 0, gf, gw, 0, 0) end
  end
end

-- #553: is spell id in your spellbook (DR.Train.Known), memoised until a spell is learned; false off the game
local knownMemo = {}
function PS.Known(id)
  local T = DR.Train
  if not (T and T.Known) then return false end
  local v = knownMemo[id]
  if v == nil then v = T.Known(id) and true or false; knownMemo[id] = v end
  return v
end
if DR.On then DR:On("LEARNED_SPELL_IN_TAB", function() knownMemo = {} end) end
-- #553: R.teach {ability = level} less those you know (PS.Known(R.teachSpell[id]), the game's) -> teach or nil, and
-- the marks of the abilities the stages behind you taught (before from.i, skipped or done)
local function teachOf(R, m, from)
  local T = R.teach
  if type(T) ~= "table" then return nil, NOUP end
  local known, sp, teach = PS.Known, type(R.teachSpell) == "table" and R.teachSpell or NOUP, nil
  for id, lv in pairs(T) do
    if not (known and sp[id] and known(sp[id])) then teach = teach or {}; teach[id] = lv end
  end
  if not teach then return nil, NOUP end
  local up, i0, skip, share = NOUP, floor(tonumber(from.i) or 1), from.skip or NOUP, from.share or NOUP
  for j, a in ipairs(m.list) do
    if a.teach and (j < i0 or skip[j] or (tonumber(share[j]) or 1) <= 0) then up = learned(up, a.teach) end
  end
  return teach, up
end

-- #614: the fastest group wait among the roles a class's spec can fill (Role.lua SpecRoles), "dps" when it is not known
function PS.SpecRole(class, spec)
  local R, M = DR.RoleWait, DR.Model
  local set = class and R and R.SpecRoles and R.SpecRoles(class, spec or "")
  local best, bw
  for r in pairs(set or NO_LIST) do
    local w = M and M.DUNGEON and M.DUNGEON.WAIT[r]
    if w and (not bw or w < bw or (w == bw and r < best)) then best, bw = r, w end
  end
  return best or "dps"
end
-- #614: what a dungeon price reads from dg: the role, the wait and the gear signature (dg.gsig: the worn gear and the
-- level, Plan.GearSig), so a new piece of gear re-keys the memo and the stays.
function PS.DgSig(dg)
  return tostring(dg.role) .. "/" .. tostring(dg.wait) .. (dg.gsig and ("/g" .. tostring(dg.gsig)) or "")
end

-- The pricing context of a re-time: the memos of its party, factors and tools, your level and zone. new #88's tools
-- (nil: the plan as searched): from.mount (the level you ride from; 61: never), from.food = {from, pct, dur, eat, cost
-- (s a food: eating, buying, copper)}, from.aid (First Aid from this level), from.bag = {from, pct, dur, setup, kills} (#485).
local function context(R, m, from)
  local party = tonumber(from.party)
  if party and party <= 1 then party = nil end
  -- #215: from.mate = {d (the partner's level less yours, kept as you level), class}: the duo is the party
  local mate = type(from.mate) == "table" and tonumber(from.mate.d) and from.mate or nil
  if mate then party = nil end
  local f, spec, pf = from.f, from.spec, from.pf
  local mlv = tonumber(from.mount)
  if mlv == PS.K.mountLevel then mlv = nil end
  local food = type(from.food) == "table" and from.food or nil
  local aid = tonumber(from.aid)
  local ck = tostring(party) .. ":" .. tostring(f) .. ":" .. tostring(spec) .. ":" .. tostring(pf)
  if food then ck = ck .. ":food" .. tostring(food.from) .. ":" .. tostring(food.pct) end
  if aid then ck = ck .. ":aid" .. tostring(aid) end
  local pot = type(from.pot) == "table" and from.pot or nil -- #554: {from, buy (s a potion), lam}
  if pot then ck = ck .. ":pot" .. tostring(pot.from) .. ":" .. tostring(pot.buy) .. ":" .. tostring(pot.lam) end
  local bag = type(from.bag) == "table" and from.bag or nil
  local bagK = bag and bag.kills and bag.pct > bag.setup / bag.dur or nil -- (the grinds' memo: only a bag on kill XP)
  if bagK then ck = ck .. ":bag" .. tostring(bag.from) .. ":" .. tostring(bag.pct) end
  if mate then ck = ck .. ":duo" .. tostring(mate.d) .. ":" .. tostring(mate.class) end
  local dg = type(from.dg) == "table" and from.dg or nil -- #214: your dungeon role and wait (Plan.DungeonCtx)
  if dg then ck = ck .. ":dg" .. PS.DgSig(dg) end
  -- #481: from.race, the race objective: kill and grind seconds x PS.K.raceCrowd
  -- #598: the crowd is the spec's (from.tree), so c.race is the factor itself
  local race = from.race and DR.SpecTraits.RaceCrowd(R.class, from.tree)
  race = race ~= 1 and race or nil
  if race then ck = ck .. ":race" .. tostring(race) end
  local cx, gx = m.memo[ck], m.gmemo[ck]
  if not cx then cx, gx = {}, {}; m.memo[ck], m.gmemo[ck] = cx, gx end
  local teach, up = teachOf(R, m, from)
  return { S = { travel = 0, kill = 0, fixed = 0, grind = 0 }, L = max(1, min(60, tonumber(from.L) or tonumber(R.L0) or 1)),
    cx = cx, gx = gx, cls = R.class, tree = from.tree, party = party, f = f, spec = spec, pf = pf, mlv = mlv, food = food, aid = aid,
    mate = mate, dg = dg, race = race, bag = bag, bagK = bagK, pot = pot, teach = teach, up = up }
end

-- The seconds of an action spread over the levels it crossed, by their XP (r.lv, new #88: for the gold earned there).
local function spread(lv, L0, L1, sec)
  if sec <= 0 then return end
  local tot = L1 > L0 + 1e-9 and xpBetween(L0, L1) or 0
  if tot <= 0 then
    local l = floor(L0)
    lv[l] = (lv[l] or 0) + sec
    return
  end
  local L = L0
  while L < L1 - 1e-9 and L < 60 do
    local l = floor(L)
    local upto = min(L1, l + 1)
    lv[l] = (lv[l] or 0) + sec * (upto - L) * XP[l] / tot
    L = upto
  end
end

-- PS.Retime(R, from) -> r. R = {class, e, seq, edge, z0, L0}; from = {i, L, zone, here, share, skip, party, f, spec, pf,
--   strict, per, lv, pause, mount, food, aid, kf, parts}; r = {S, mean, sd, L, n, sec, fin, at, lv, foods, parts,
--   finParts}. new #126: strict knows topUp, not topUpHome: the game re-times non-strict.
function PS.Retime(R, from)
  from = from or {}
  local m = metaOf(R)
  local list, edge = m.list, R.edge or {}
  local c = context(R, m, from)
  local S = c.S
  local i0 = max(1, floor(tonumber(from.i) or 1))
  c.zone = from.zone
  if c.zone == nil then c.zone = list[i0 - 1] and list[i0 - 1].zone or R.z0 end
  local w = m.w
  -- #265: from.kf = {travel, kill, fixed, grind}: your learned factors on the kinds (Plan.Kinds.RetimeFactors)
  local kf = type(from.kf) == "table" and from.kf or nil
  if kf then
    w = { travel = w.travel * (tonumber(kf.travel) or 1), kill = w.kill * (tonumber(kf.kill) or 1),
      fixed = w.fixed * (tonumber(kf.fixed) or 1), grind = w.grind * (tonumber(kf.grind) or 1) }
  end
  local per, at = from.per and {} or nil, from.per and {} or nil
  local lv = from.lv and {} or nil
  local share, skip, strict = from.share or {}, from.skip or {}, from.strict
  local n, first = 0, true
  local parts
  if from.parts then
    parts = {}
    c.P = { kf = 0, kw = 0, gf = 0, gw = 0, fl = 0, bt = 0 }
  end
  -- #265: the parts played between two snapshots, weighted as the mean
  local function partsSince(t0, k0, f0, g0, p0)
    local P = c.P
    return { t = (S.travel - t0) * w.travel, k = (S.kill - k0) * w.kill, f = (S.fixed - f0) * w.fixed,
      g = (S.grind - g0) * w.grind, kf = (P.kf - p0.kf) * w.kill, kw = (P.kw - p0.kw) * w.kill,
      gf = (P.gf - p0.gf) * w.grind, gw = (P.gw - p0.gw) * w.grind, fl = (P.fl - p0.fl) * w.travel,
      bt = (P.bt - p0.bt) * w.travel }
  end
  local function snap() local P = c.P return { kf = P.kf, kw = P.kw, gf = P.gf, gw = P.gw, fl = P.fl, bt = P.bt } end
  for j = i0, #list do
    local a = list[j]
    if not skip[j] and not a.tail then
      local t0, k0, f0, g0 = S.travel, S.kill, S.fixed, S.grind
      local p0 = parts and snap()
      local L0 = c.L
      if at then at[j] = c.L end
      local sh = max(0, min(1, tonumber(share[j]) or 1))
      -- (here or part-done: no leg to the first stage played, after a catch-up grind too, as the repair prices it)
      if act(c, a, edge[j], first and (from.here or sh < 1), sh, strict) then
        n = n + 1
        if a.k == "stage" then first = false end
      end
      if from.pause and j % 4 == 0 then from.pause() end
      if per or lv then
        local d = (S.travel - t0) * w.travel + (S.kill - k0) * w.kill + (S.fixed - f0) * w.fixed + (S.grind - g0) * w.grind
        if per then per[j] = d end
        if lv then spread(lv, L0, c.L, d) end
      end
      if parts then parts[j] = partsSince(t0, k0, f0, g0, p0) end
    end
  end
  -- short of the goal: the forced grind, level by level, at the plan's own camps (PS.Replay's finish)
  local g0, f0, L0 = S.grind, S.fixed, c.L
  local t0, k0, p0 = S.travel, S.kill, parts and snap()
  finishAt(c, m)
  if lv then spread(lv, L0, c.L, (S.grind - g0) * w.grind + (S.fixed - f0) * w.fixed) end
  local finParts = parts and partsSince(t0, k0, f0, g0, p0)
  c.P = nil
  local fin = (S.grind - g0) * w.grind
  if kf then
    for _, k in ipairs(PS.KINDS) do S[k] = S[k] * (tonumber(kf[k]) or 1) end
  end
  local mean, sd = stats(S, m.M)
  return { S = S, mean = mean, sd = sd, L = c.L, n = n, sec = per, at = at, fin = fin, lv = lv,
    foods = c.foods or 0, parts = parts, finParts = finParts }
end

-- #121: the locals the zone swap's re-flow prices with (PS._)
PS._.act, PS._.finishAt, PS._.context, PS._.legSec = act, finishAt, context, legSec
PS._.spread, PS._.stagePrice = spread, stagePrice

return PS
