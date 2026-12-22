-- Profession mode (#821): /dr profession mining|herbalism [<node>] | off. The live arrow leaves the level route and goes
-- known node to known node: the most skill points a minute (no node named), or the most target nodes a minute (the named
-- type and every type above it you can gather now). PM.Pick is pure (tests: block_profmode821.lua).
local _, DR = ...
local Live = DR.Live
local floor, min, max, huge = math.floor, math.min, math.max, math.huge
local format, tostring, tonumber, type, pairs, ipairs = string.format, tostring, tonumber, type, pairs, ipairs

local PM = { mode = nil, memo = {} }
DR.ProfMode = PM
PM.K = {
  CELL = 5,         -- percent: a place is the spots on one cell of this size
  OCC = 0.25,       -- the share of spots that hold a node when you come (Gather.K.OCC); learned empties and gathers move it
  OCC_MIN = 0.03,   -- a spot found empty often still counts this much
  WORK_SEC = 5,     -- s: the cast and the loot of one node. ESTIMATE
  DANGER_SEC = 180, -- s: the price of a place with a camp 3+ above you (G.Danger), per loop. ESTIMATE
  SWITCH = 1.2,     -- the loop you are on keeps going until another place's rate beats it by this factor
  HOLD_SEC = 15,    -- s: the node the arrow points at keeps it against one this much closer
  TOUR_MAX = 40,    -- spots of a place in its priced loop (the nearest-neighbour tour)
  CAP = 300,        -- the skill the mode ends at
  PRIO = 65,        -- the arrow's line priority (a node from the level route is 60)
}
local K = PM.K

local PROFS = { mining = "Mining", mine = "Mining", herbalism = "Herbalism", herb = "Herbalism", herbs = "Herbalism",
  herbing = "Herbalism", skinning = "Skinning", skin = "Skinning" }
local GM = { Mining = "Mining", Herbalism = "Herb Gathering" }

-- The skill chance of a node: Value.NodeChance, else by colour (orange 1, yellow 0.5, green 0.15).
function PM.Chance(rank, req)
  local V = DR.Value
  if V and V.NodeChance then return V.NodeChance(rank, req) end
  if rank < req then return 0 elseif rank < req + 25 then return 1 elseif rank < req + 50 then return 0.5
  elseif rank < req + 100 then return 0.15 end
  return 0
end

-- The node types a name means (loose: every word in the node's name) and every type with a higher requirement:
-- prof "Mining" | "Herbalism", node "thorium" -> {id = true}, the named type's name; nil when nothing matches.
function PM.Want(prof, node)
  local reqs, names = Live.REQ[GM[prof] or ""], Live.NODE_NAME
  if not (reqs and type(node) == "string" and node:find("%S")) then return nil end
  local words = {}
  for w in node:lower():gmatch("%a+") do if w ~= "vein" and w ~= "deposit" then words[#words + 1] = w end end
  local base, baseName
  for id, req in pairs(reqs) do
    local n = (names[id] or ""):lower()
    local all = #words > 0
    for _, w in ipairs(words) do if not n:find(w, 1, true) then all = false break end end
    if all and (not base or req < base or (req == base and #n < #baseName)) then base, baseName = req, names[id] end
  end
  if not base then return nil end
  local want = {}
  for id, req in pairs(reqs) do if req >= base then want[id] = true end end
  return want, baseName
end

-- A spot's worth: skill mode the chance of a point, material mode 1 for a wanted type; 0 above your skill.
function PM.Worth(st, id, req)
  if not req or req > st.rank then return 0 end
  if st.want then return st.want[id] and 1 or 0 end
  if st.max and st.rank >= st.max then return 0 end
  return (st.chance or PM.Chance)(st.rank, req)
end

-- The nearest-neighbour loop over a place's spots from its first one, in seconds of travel.
local function tour(st, list)
  local n = min(#list, K.TOUR_MAX)
  if n < 2 then return 0 end
  local used, cur, sec = { [1] = true }, list[1], 0
  for _ = 2, n do
    local bi, bd
    for j = 2, n do
      if not used[j] then
        local d = st.yd(cur.x, cur.y, list[j].x, list[j].y) or huge
        if not bd or d < bd then bi, bd = j, d end
      end
    end
    used[bi], sec, cur = true, sec + st.sec(bd), list[bi]
  end
  return sec + st.sec(st.yd(cur.x, cur.y, list[1].x, list[1].y) or 0)
end

-- st = {rank, max, want?, chance?, spots = {{key, x, y, id, req, occ, skip}}, px, py, yd(x1, y1, x2, y2), sec(yd),
-- danger(place)?, cur (key)?, curPlace?} -> {key, x, y, id, req, d, rate (worth/s of the loop), place}, or nil.
function PM.Pick(st)
  local q, places, order = K.CELL / 100, {}, {}
  for _, s in ipairs(st.spots) do
    local v = not s.skip and PM.Worth(st, s.id, s.req) * (s.occ or K.OCC) or 0
    if v > 0 then
      local pk = floor(s.x / q) * 1000 + floor(s.y / q)
      local p = places[pk]
      if not p then p = { key = pk, list = {}, v = 0 }; places[pk] = p; order[#order + 1] = p end
      s.v = v
      p.list[#p.list + 1], p.v = s, p.v + v
    end
  end
  local best, bestR
  for _, p in ipairs(order) do
    local near
    for _, s in ipairs(p.list) do
      s.d = st.yd(st.px, st.py, s.x, s.y) or huge
      if not near or s.d < near.d then near = s end
    end
    local loop = tour(st, p.list) + #p.list * K.WORK_SEC + (st.danger and st.danger(p) or 0)
    p.rate = p.v / max(1, loop)
    local eff = p.v / max(1, loop + st.sec(near.d))
    if st.curPlace == p.key then eff = eff * K.SWITCH end
    p.eff = eff
    if not bestR or eff > bestR then best, bestR = p, eff end
  end
  if not best then return nil end
  local pick, pickS
  for _, s in ipairs(best.list) do
    local t = st.sec(s.d) + K.WORK_SEC - (s.key == st.cur and K.HOLD_SEC or 0)
    local score = s.v / max(1, t)
    if not pickS or score > pickS then pick, pickS = s, score end
  end
  return { key = pick.key, x = pick.x, y = pick.y, id = pick.id, req = pick.req, d = pick.d, rate = best.rate,
    place = best.key }
end

-- The skill of the next colour band of a node type (or the rank cap, whichever comes first).
function PM.NextBand(rank, req, cap)
  for _, e in ipairs({ req + 25, req + 50, req + 100 }) do
    if rank < e then return min(e, cap or e) end
  end
  return cap
end

-- "/dr profession ..." -> {prof, node, want, name} | "off" | "status", or nil and why
function PM.Parse(rest)
  local s = tostring(rest or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if s == "" then return "status" end
  local w, node = s:match("^(%S+)%s*(.*)$")
  if w == "off" or w == "stop" then return "off" end
  local prof = PROFS[w]
  if not prof then return nil, "not a gathering profession: " .. w end
  if prof == "Skinning" then return DR.ProfModeSkin.Parse(node) end -- #822
  if node == "" then return { prof = prof } end
  local want, name = PM.Want(prof, node)
  if not want then return nil, format("no %s node is called %q", prof, node) end
  return { prof = prof, node = node, want = want, name = name }
end

local function hours(sec)
  if not sec or sec ~= sec or sec == huge then return "?" end
  if sec < 3600 then return format("%d min", floor(sec / 60 + 0.5)) end
  return format("%.1f h", sec / 3600)
end

PM.Tour, PM.Hours = tour, hours -- (#822: ProfModeSkin.lua)

local spots = {}
local function occOf(lg, key, src)
  local e, m = lg and lg.empty[key] or 0, lg and lg.mined[key] or 0
  return max(K.OCC_MIN, min(1, K.OCC * (1 + m) / (1 + e) * (src == "own" and 1.2 or 1)))
end

-- The live tick (Live:TickParts): the mode's arrow and its line, or nil when the mode is off or has nothing here.
function PM:Tick(L, out, map, px, py, now)
  local m = self.mode
  if not (m and map and px) then return nil end
  if m.prof == "Skinning" then return DR.ProfModeSkin:Tick(m, L, out, map, px, py, now) end -- #822
  local g
  for _, p in ipairs(Live.GATHER_PROFS) do if p.key == m.prof then g = p end end
  local sk = g and L.skills[g.key]
  if not (sk and sk.rank) then self.status = "you have no " .. m.prof return nil end
  if not m.want and sk.rank >= K.CAP then
    self.mode = nil
    if PM.Zone then PM.Zone.Save(nil) end
    DR.Print(format("profession mode: %s is %d, the mode is off", m.prof, sk.rank))
    return nil
  end
  local dist01, reqs = Live._.dist01, Live.REQ[g.gm]
  local lg = Live._.saved()
  local c = L:Nodes(g, map)
  local x, y = px / 100, py / 100
  for i = #spots, 1, -1 do spots[i] = nil end
  for i = 1, c.n do
    local key, id = map .. ":" .. c.key[i], c.id[i]
    local ra = L.rareAt[key]
    if ra and ra.t > now then id = ra.id end
    local confirmed = (L.confirmed[key] or 0) > now
    local p = L.pending[key]
    local skip = (L.visited[key] or 0) > now or (not confirmed and p and p.close) or L:NearMined(map, c.x[i], c.y[i], now)
    spots[#spots + 1] = { key = key, x = c.x[i], y = c.y[i], id = id, req = reqs[id], skip = skip,
      occ = confirmed and 1 or occOf(lg, key, c.src[i]) }
  end
  local V, mounted = DR.Value, IsMounted and DR.Plain(IsMounted()) and true or false
  local level = DR.U and DR.U.level and DR.U.level() or 1
  local memo = self.memo
  local st = { rank = sk.rank, max = sk.max, want = m.want, spots = spots, px = x, py = y, cur = self.cur,
    curPlace = self.place, yd = function(a, b, c2, d) return dist01(map, a, b, c2, d) end,
    sec = function(yd) return V.DetourSec(yd, mounted) end,
    danger = function(p)
      local dk = map .. ":" .. p.key
      local e = memo[dk]
      if not e or now - e.t > 60 then
        local s = p.list[1]
        e = { t = now, v = DR.Gather and DR.Gather.Danger(map, s.x, s.y, level) and K.DANGER_SEC or 0 }
        memo[dk] = e
      end
      return e.v
    end }
  local r = PM.Pick(st)
  local Z = PM.Zone -- the trainer at the rank cap, or another zone that beats this map after the trip (ProfModeZone.lua)
  if Z then
    local okZ, zw = pcall(Z.Tick, Z, L, out, g, sk, m, map, x, y, r, st, now)
    if not okZ then DR:Error("live profession zone", zw) elseif zw then self.cur, self.place = nil, nil return zw end
  end
  if not r then
    self.cur, self.place = nil, nil
    self.status = sk.max and sk.rank >= sk.max and sk.max < K.CAP
      and format("%s %d/%d: the rank cap - train the next rank at a %s trainer", m.prof, sk.rank, sk.max, m.prof)
      or format("no known %s here gives %s: %s", m.name or "node", m.want and "it" or "skill",
        Z and Z.scan and Z.scan.done and "no other zone pays the trip" or "looking at the other zones")
    out[#out + 1] = { text = self.status, c = Live._.COLOR.mild, prio = K.PRIO }
    return nil
  end
  self.cur, self.place = r.key, r.place
  local name = Live.NODE_NAME[r.id] or "node"
  local perH = r.rate * 3600
  local tail
  if m.want then tail = format("%d %s/h", floor(perH + 0.5), m.name)
  else
    local band = PM.NextBand(sk.rank, r.req, sk.max) or sk.rank
    tail = format("%d skill/h, %d in %s, %d in %s", floor(perH + 0.5), band, hours((band - sk.rank) / r.rate),
      K.CAP, hours((K.CAP - sk.rank) / r.rate))
  end
  self.status, self.tail = format("%s %d yd - %s", name, floor(r.d + 0.5), tail), tail
  out[#out + 1] = { text = format("%s mode: %s", m.prof, self.status), c = Live._.COLOR.gather, prio = K.PRIO }
  return { map = map, x = r.x * 100, y = r.y * 100, title = name .. " (" .. m.prof .. " mode)", prio = K.PRIO,
    kind = "profession", key = "profmode:" .. r.key, head = format("%s: %s", g.verb or "Gather", name),
    act = format("%s the %s \194\183 %s", g.verb or "Gather", name, tail) }
end

local function refresh()
  Live.skillsT = nil
  if Live.Tick then pcall(Live.Tick, Live) end
  if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
end

DR.commands.profession = function(rest)
  local m, why = PM.Parse(rest)
  if not m then DR.Print("profession: " .. tostring(why) .. ". Use: /dr profession mining|herbalism [<node>] | skinning [<leather>] | off") return end
  if m == "off" then
    PM.mode, PM.cur, PM.place, PM.status, PM.tail = nil, nil, nil, nil, nil
    if PM.Zone then PM.Zone.Save(nil); PM.Zone.Reset() end
    DR.Print("profession mode is off: back to the leveling route")
    return refresh()
  end
  if m == "status" then
    local cur = PM.mode
    DR.Print(cur and format("profession mode: %s%s - %s", cur.prof, cur.name and (", " .. cur.name .. " and up") or "",
      tostring(PM.status or "working it out")) or "profession mode is off (/dr profession mining|herbalism|skinning [<node>])")
    return
  end
  PM.mode, PM.cur, PM.place, PM.status, PM.tail = m, nil, nil, nil, nil
  if PM.Card then PM.Card.Start(m) end -- #827: the session starts here
  if PM.Zone then PM.Zone.Save(m); PM.Zone.Reset() end
  DR.Print(format("profession mode: %s, %s. /dr profession off goes back to leveling", m.prof,
    m.name and ("the most " .. m.name .. " and up a minute") or "the most skill a minute"))
  refresh()
end
