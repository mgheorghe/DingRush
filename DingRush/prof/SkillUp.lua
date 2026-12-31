-- Live, part 4/13 (#153): what around you still gives a gathering skill-up (#55).
local _, DR = ...
local Live = DR.Live
local min, max = math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
local tsort = table.sort
-- #153: the earlier parts' locals (Live._)
local REQ, GATHER, okv, npcIDFromGUID = Live._.REQ, Live._.GATHER, Live._.okv, Live._.npcIDFromGUID
local inCombat, busy, zoneSize, dist01 = Live._.inCombat, Live._.busy, Live._.zoneSize, Live._.dist01
local colour, nodeCache, GM, nodeName, qdb = Live._.colour, Live._.nodeCache, Live._.GM, Live._.nodeName, Live._.qdb
local fmtRate = Live._.fmtRate
local areaUi = Live._.areaUi
-- #55: what around you still gives a gathering skill-up (the professions tile, the Mining / Herbalism row, node tooltips). Classic bands: red below the
-- requirement, orange to +25, yellow to +50, green to +100, grey after (and at the rank cap). GatherInfo and SkinInfo are cached per profession until a
-- map or skill change, or RECALC_SEC after you moved MOVE_YD (MAX_SEC at most). No new file-level locals.
do
  -- #261: registered as LiveSkillUp (GatherInfo and SkinInfo caches, the count radius)
  local SK = { NEAR_YD = 500, RECALC_SEC = 15, MOVE_YD = 100, MAX_SEC = 60 }
  Live.SkillK = SK
  local UP = { orange = 3, yellow = 2, green = 1 } -- bands that give skill-ups, best first
  local WORD = { orange = "orange", yellow = "yellow", green = "green", gray = "grey", red = "too high" }
  local HEX = { orange = "ff8040", yellow = "ffff00", green = "40c040", gray = "9d9d9d", red = "ff4040" }
  local cache, skinPts = {}, {}
  Live.BAND_HEX, Live.BAND_UP = HEX, UP

  -- Forget node lists and the #55 caches (tests; new node data).
  function Live.ResetNodes()
    for k in pairs(nodeCache) do nodeCache[k] = nil end
    for k in pairs(cache) do cache[k] = nil end
    for k in pairs(skinPts) do skinPts[k] = nil end
    if DR.Gather and DR.Gather.Reset then DR.Gather.Reset() end -- new #90
  end

  -- The band of a requirement at a skill; at the rank cap nothing gives a skill-up.
  function Live.Band(rank, maxRank, req)
    local c = colour(rank, req)
    if c ~= "red" and maxRank and maxRank > 0 and rank >= maxRank then c = "gray" end
    return c
  end
  function Live.ShortNode(name) return ((tostring(name):gsub(" Vein$", ""):gsub(" Deposit$", ""))) end
  -- Classic: the Skinning skill a mob of this level needs
  function Live.SkinReq(level)
    level = tonumber(level) or 1
    return level <= 10 and 1 or level <= 20 and (level * 10 - 100) or level * 5
  end

  local function better(a, b) -- a beats b as the reason to show the row
    if not b then return true end
    if (a.rare and true or false) ~= (b.rare and true or false) then return not a.rare end -- #69: rare last
    if UP[a.band] ~= UP[b.band] then return UP[a.band] > UP[b.band] end
    return (a.near or 0) > (b.near or 0)
  end
  local function finish(info)
    tsort(info.types, function(a, b) if a.req ~= b.req then return a.req < b.req end return a.id < b.id end)
    for _, t in ipairs(info.types) do
      if (t.near or 0) > 0 and UP[t.band] and better(t, info.best) then info.best = t end
    end
    local b = info.best
    if b and b.rare then
      info.why = format("%s (rare, on %s spots) \195\151%d nearby (%s)", b.name, b.on or "?", b.near, WORD[b.band])
    elseif b then
      info.why = format("%s \195\151%d nearby (%s)", b.name, b.near, WORD[b.band])
    end
    return info
  end
  local function cached(key, rank, maxRank, map, x, y, now, compute)
    local c = cache[key]
    if c and c.map == map and c.rank == rank and c.max == maxRank and now - c.t < SK.MAX_SEC then
      local moved = dist01(map, x, y, c.x, c.y)
      if now - c.t < SK.RECALC_SEC or (moved and moved < SK.MOVE_YD) then return c.info end
    end
    local info = compute()
    cache[key] = { map = map, x = x, y = y, rank = rank, max = maxRank, t = now, info = info }
    return info
  end

  -- Mining / Herbalism: the node types on the map (Live:Nodes) with their band, count within NEAR_YD and on the map;
  -- nil without node data for the map. {types = {{id, name, short, req, band, near, zone, d}}, best, why}
  function Live:GatherInfo(key, rank, maxRank, map, px, py, now)
    local prof
    for _, g in ipairs(GATHER) do if g.key == key or g.gm == key then prof = g end end
    rank = tonumber(rank)
    if not (prof and rank) then return nil end
    if not map then map, px, py = DR.Pos() end
    if not (map and px and py and zoneSize(map)) then return nil end
    local x, y = px / 100, py / 100
    return cached(prof.key, rank, maxRank, map, x, y, now or GetTime(), function()
      local c = self:Nodes(prof, map)
      if c.n == 0 and not Live.HasNodeMap(prof, map) then return nil end -- no node data: can't tell
      local reqs, gm, by, info = REQ[prof.gm], GM(), {}, { prof = prof.key, verb = prof.verb, types = {}, rank = rank }
      for i = 1, c.n do
        local id = c.id[i]
        local req = reqs[id]
        if req then
          local t = by[id]
          if not t then
            local name = nodeName(gm, prof, id)
            t = { id = id, name = name, short = Live.ShortNode(name), req = req, band = Live.Band(rank, maxRank, req),
              near = 0, zone = 0 }
            by[id] = t
            info.types[#info.types + 1] = t
          end
          t.zone = t.zone + 1
          local d = dist01(map, x, y, c.x[i], c.y[i])
          if d and d <= SK.NEAR_YD then
            t.near = t.near + 1
            if not t.d or d < t.d then t.d = d end
          end
        end
      end
      -- #69: the rare veins that share the common types' spots (Silver on Tin, Gold and Mithril on Iron,
      -- Truesilver on Mithril), listed when the map has none of their own: near = the common type's spots
      local with = Live.RARE_WITH[prof.gm] or {}
      local n0 = #info.types
      for k = 1, n0 do
        local t = info.types[k]
        for _, rid in ipairs(with[t.id] or {}) do
          local req = reqs[rid]
          local r = by[rid]
          if req and not r then
            local name = nodeName(gm, prof, rid)
            r = { id = rid, name = name, short = Live.ShortNode(name), req = req, band = Live.Band(rank, maxRank, req),
              near = t.near, zone = 0, d = t.d, rare = true, on = t.short }
            by[rid] = r
            info.types[#info.types + 1] = r
          elseif r and r.rare and t.near > r.near then
            r.near, r.d, r.on = t.near, t.d, t.short
          end
        end
      end
      return finish(info)
    end)
  end

  -- Spawn points of a learned beast on a map, cached.
  local function spawnsOn(id, map)
    local k = id .. "@" .. map
    local pts = skinPts[k]
    if pts then return pts end
    pts = {}
    local spawns = qdb("NpcDB", id, "spawns")
    if type(spawns) == "table" then
      for area, list in pairs(spawns) do
        if type(list) == "table" and areaUi(area) == map then
          for _, p in ipairs(list) do
            if type(p) == "table" and p[1] and p[2] then pts[#pts + 1] = { p[1] / 100, p[2] / 100 } end
          end
        end
      end
    end
    skinPts[k] = pts
    return pts
  end
  -- The best band over a level range (a mob you can't skin yet is red).
  local function skinBand(rank, maxRank, lo, hi)
    local best, bestReq
    for L = lo, hi do
      local req = Live.SkinReq(L)
      local b = Live.Band(rank, maxRank, req)
      if not best or (UP[b] or 0) > (UP[best] or 0) then best, bestReq = b, req end
    end
    return best, bestReq
  end

  -- Skinning: beasts on plates, and QuestieDB spawns within NEAR_YD of NPCs learned as beasts (DingRushDB.ctype
  -- "B"). {types = {{id, name, minL, maxL, req, band, near}}, best, why}
  function Live:SkinInfo(rank, maxRank, map, px, py, now)
    rank = tonumber(rank)
    if not rank then return nil end
    if not map then map, px, py = DR.Pos() end
    if not (map and px and py and zoneSize(map)) then return nil end
    local x, y = px / 100, py / 100
    now = now or GetTime()
    local info = cached("Skinning", rank, maxRank, map, x, y, now, function()
      local out = { prof = "Skinning", verb = "Skin", types = {} }
      local db = type(DingRushDB) == "table" and type(DingRushDB.ctype) == "table" and DingRushDB.ctype or {}
      for id, t in pairs(db) do
        if t == "B" and type(id) == "number" then
          local n = 0
          for _, p in ipairs(spawnsOn(id, map)) do
            local d = dist01(map, x, y, p[1], p[2])
            if d and d <= SK.NEAR_YD then n = n + 1 end
          end
          if n > 0 then
            local lo = tonumber(qdb("NpcDB", id, "minLevel"))
            local hi = tonumber(qdb("NpcDB", id, "maxLevel")) or lo
            lo = lo or hi
            if lo and hi then
              local band, req = skinBand(rank, maxRank, lo, max(lo, hi))
              out.types[#out.types + 1] = { id = id, name = self:NpcName(id) or ("npc " .. id), minL = lo, maxL = hi,
                req = req, band = band, near = n }
            end
          end
        end
      end
      return out
    end)
    if not info then return nil end
    -- beasts in nameplate range right now (not cached: they come and go)
    local live = { prof = "Skinning", verb = "Skin", types = {} }
    for _, t in ipairs(info.types) do live.types[#live.types + 1] = t end
    if UnitExists then
      local seen = {}
      for _, t in ipairs(info.types) do seen[t.id] = true end -- already counted from QuestieDB
      local db = type(DingRushDB) == "table" and type(DingRushDB.ctype) == "table" and DingRushDB.ctype or {}
      for _, u in ipairs(Live.PlateUnits()) do -- #182
        if UnitExists(u) and not UnitIsDead(u) and not UnitIsPlayer(u) then
          local id = npcIDFromGUID(UnitGUID(u))
          local okC, ct = false, nil
          if UnitCreatureType then okC, ct = pcall(UnitCreatureType, u) end
          local beast = (okC and okv(ct) and ct == "Beast") or (id and db[id] == "B")
          local level = UnitLevel(u)
          if id and beast and type(level) == "number" and level > 0 and not seen[id] then
            seen[id] = true
            local band, req = skinBand(rank, maxRank, level, level)
            local name = UnitName(u)
            live.types[#live.types + 1] = { id = id, name = okv(name) and name or ("npc " .. id), minL = level,
              maxL = level, req = req, band = band, near = 1, inView = true }
          end
        end
      end
    end
    return finish(live)
  end

  -- "mine Tin, Silver, Iron · skip Copper (grey), Gold (needs 155)": the node types on the map
  -- that give skill-ups (nearby first, then the most common; at most 3, by requirement), then
  -- the ones to pass: up to 2 grey and up to 2 too high (the lowest requirement first).
  local function more(a, b)
    if ((a.near or 0) > 0) ~= ((b.near or 0) > 0) then return (a.near or 0) > 0 end
    if (a.zone or 0) ~= (b.zone or 0) then return (a.zone or 0) > (b.zone or 0) end
    return a.req < b.req
  end
  local function byReq(a, b) return a.req < b.req end
  local function top(list, n, cmp)
    tsort(list, cmp)
    local o = {}
    for i = 1, min(n, #list) do o[i] = list[i] end
    return o
  end
  function Live.GatherText(info)
    if type(info) ~= "table" or type(info.types) ~= "table" or #info.types == 0 then return nil end
    local good, grey, high = {}, {}, {}
    for _, t in ipairs(info.types) do
      if UP[t.band] then good[#good + 1] = t
      elseif t.rare then -- #69: a rare vein that gives nothing isn't worth naming
      elseif t.band == "gray" then grey[#grey + 1] = t else high[#high + 1] = t end
    end
    good = top(good, 3, more)
    tsort(good, byReq)
    -- new #90: the first too-high type a few points away is coming, not to skip: "Gold at 155 (2 more)"
    local soon
    local all = top(high, #high, byReq)
    local h1 = all[1]
    local G = DR.Gather
    if h1 and info.rank and G and G.K and h1.req - info.rank > 0 and h1.req - info.rank <= G.K.SOON then
      soon = format("%s at %d (%d more)", h1.short or h1.name, h1.req, h1.req - info.rank)
      table.remove(all, 1)
    end
    grey, high = top(grey, 2, more), top(all, 2, byReq)
    local names = {}
    for _, t in ipairs(good) do names[#names + 1] = (t.short or t.name) .. (t.rare and " (rare)" or "") end
    local text = #names > 0 and ((info.verb or "Gather"):lower() .. " " .. table.concat(names, ", ")) or "no skill-ups here"
    if soon then text = text .. " \194\183 " .. soon end
    local skip = {}
    if #grey > 0 then
      local g = {}
      for _, t in ipairs(grey) do g[#g + 1] = t.short or t.name end
      skip[1] = table.concat(g, ", ") .. " (grey)"
    end
    for i, t in ipairs(high) do skip[#skip + 1] = (t.short or t.name) .. format(i == 1 and " (needs %d)" or " (%d)", t.req) end
    if #skip > 0 then text = text .. " \194\183 skip " .. table.concat(skip, ", ") end
    return text
  end

  local CHANCE = { orange = "sure", yellow = "likely", green = "possible" }
  local function rgb(b)
    local h = HEX[b] or "ffffff"
    return tonumber(h:sub(1, 2), 16) / 255, tonumber(h:sub(3, 4), 16) / 255, tonumber(h:sub(5, 6), 16) / 255
  end
  local function bandText(t)
    if t.band == "red" then return format("needs %d", t.req) end
    if t.band == "gray" then return "grey, no skill-up" end
    return format("%s, skill-up %s", WORD[t.band] or t.band, CHANCE[t.band] or "")
  end
  -- The hover's band table: every type on the map (Skinning: the beasts around you).
  function Live.GatherTooltip(tt, info, title)
    if not (tt and tt.AddLine and type(info) == "table" and type(info.types) == "table" and #info.types > 0) then return end
    DR.Tip.Gap(tt)
    DR.Tip.Head(tt, (title or "On this map:"):gsub(":$", "")) -- #82
    for _, t in ipairs(info.types) do
      local where
      if t.rare then
        where = format("rare, on %s spots", t.on or "common")
      elseif t.zone then
        where = (t.near or 0) > 0 and format("%d nearby, %d on the map", t.near, t.zone) or format("%d on the map", t.zone)
      else
        where = t.inView and "in view" or format("%d nearby", t.near or 0)
      end
      local lv = t.minL and (t.minL == t.maxL and format(" (%d)", t.minL) or format(" (%d-%d)", t.minL, t.maxL)) or ""
      DR.Tip.Item(tt, format("|cff%s%s%s|r", HEX[t.band] or "ffffff", t.name, lv), format("%s \194\183 %s", bandText(t), where))
    end
  end

  -- "DingRush: skill-up likely (yellow)", "... no skill-up (grey)", "... needs Mining 155"
  function Live.NodeLine(profName, rank, maxRank, req)
    local b = Live.Band(rank, maxRank, req)
    local text
    if b == "red" then text = format("needs %s %d", profName, req)
    elseif b == "gray" then text = "no skill-up (grey)"
    else text = format("skill-up %s (%s)", CHANCE[b], b) end
    return "DingRush: " .. text, b
  end
  local function hasLine(tt)
    local name = tt.GetName and tt:GetName()
    if not name then return false end
    for i = 1, (tt.NumLines and tt:NumLines()) or 0 do
      local fs = _G[name .. "TextLeft" .. i]
      local t = fs and fs.GetText and fs:GetText()
      if okv(t) and type(t) == "string" and t:find("DingRush:", 1, true) then return true end
    end
    return false
  end
  -- A node tooltip (the node in the world, a minimap blip, a GatherMate2 pin): one coloured line
  -- per node type you can gather, once per tooltip.
  function Live:AnnotateNodeTooltip(tt, hits)
    if not (tt and tt.AddLine and type(hits) == "table" and #hits > 0) or hasLine(tt) then return false end
    local added = false
    for _, h in ipairs(hits) do
      local s = self.skills[h.prof.key]
      local req = REQ[h.prof.gm] and REQ[h.prof.gm][h.id]
      if s and s.rank and req then
        local text, b = Live.NodeLine(h.prof.key, s.rank, s.max, req)
        if #hits > 1 then text = "DingRush: " .. Live.ShortNode(nodeName(GM(), h.prof, h.id)) .. " - " .. text:sub(13) end
        tt:AddLine(text, rgb(b))
        added = true
      end
    end
    if added and tt.Show and tt.IsShown and tt:IsShown() then tt:Show() end -- resize
    return added
  end
end

-- #363: ob's hunt points within ObjectiveK.HUNT_AT_YD of the first of `ats` (the router's chosen camps, step.huntAt)
-- near which it has any; nil for none. Kept for one objective, map and list at a time (no garbage on a tick).
function Live:HuntAtPoints(ob, map, ats)
  local r = Live.ObjectiveK.HUNT_AT_YD
  local c = self.huntAtC
  if c and c.ob == ob.key and c.map == map and c.ats == ats and c.r == r then return c.pts end
  local out
  for _, at in ipairs(ats) do
    if type(at) == "table" and at.map == map and at.x and at.y then
      for _, p in ipairs(self:HuntPoints(ob, map)) do
        local d = dist01(map, at.x / 100, at.y / 100, p.x / 100, p.y / 100)
        if d and d <= r then out = out or {}; out[#out + 1] = p end
      end
      if out then break end
    end
  end
  self.huntAtC = { ob = ob.key, map = map, ats = ats, r = r, pts = out }
  return out
end

function Live:TickHunt(map, px, py, now)
  local s, ob = self.step, self.huntObj
  if not (ob and map and px and ((s and s.type == "COMPLETE") or self.huntActive)) then self.hunt = nil return nil end
  if inCombat() or busy() then return nil end
  -- #325: objectives in places apart: an object's spot is the arrow; an NPC's skips the step's one hunt area
  local sp = self.spotPick
  local spotOn = not self.huntActive and sp and sp.i and s and sp.step == s and sp.i == ob.i
  if spotOn and sp.kind == "object" then
    self.hunt = nil
    return self:SpotWaypoint(ob, map)
  end
  local a = self.active
  if self.huntActive and a and a.mob then
    -- fighting for another quest: the next spawn of the mob you're killing, not its other sources
    local npcs = {}
    for _, id in ipairs(ob.npcs) do if self:NpcName(id) == a.mob then npcs[#npcs + 1] = id end end
    if #npcs > 0 then
      ob = { key = ob.key .. "#" .. a.mob, npcs = npcs, label = ob.label, have = ob.have, need = ob.need,
        o = ob.o, item = ob.item } -- (new #129: Radar:Split reads the item's rates and the objective's kind)
    end
  end
  -- #88: a named target (unique or rare) walks its spawn points, nearest not checked first
  -- new #129: unless the objective drops from common mobs here too: then those are hunted, the rare is "if you see it"
  local R = self.Radar
  local alsoNamed
  if R then
    local okR, rw, common, named = pcall(R.Search, R, ob, map, px, py, now, (self.huntActive and a and a.q) or (s and s.q))
    if not okR then DR:Error("live radar search", rw) elseif rw then self.hunt = nil return rw
    elseif type(common) == "table" and #common > 0 then
      ob = { key = ob.key .. "#common", npcs = common, label = ob.label, have = ob.have, need = ob.need }
      alsoNamed = named
    end
  end
  -- Version 2 route: the planner's hunt area ships its spawn points isolated first; walk them
  -- in that order (QuestieDB's nearest spawn below once all are seen).
  if not self.huntActive and not spotOn then
    local w = self:TickHuntArea(ob, map, px, py, now)
    if w then return w end
  end
  local pts = self:HuntPoints(ob, map)
  if #pts == 0 then self.hunt = nil return nil end
  local x, y = px / 100, py / 100
  local best, bestD
  local cur = self.hunt
  local curOK = false
  -- #363: the router's chosen camp first (its spawns while one is still to see), then all of them
  local ats = not self.huntActive and s and s.huntAt
  local sub = type(ats) == "table" and self:HuntAtPoints(ob, map, ats) or nil
  for pass = sub and 1 or 2, 2 do
    for _, p in ipairs(pass == 1 and sub or pts) do
      local d = dist01(map, x, y, p.x / 100, p.y / 100)
      if d then
        if not self:HuntSkip(p.key, map, p.x, p.y, p.npc, d, now) and d > Live.ObjectiveK.HUNT_NEAR then
          if cur and cur.key == p.key and cur.obj == ob.key then curOK = true end
          if not bestD or d < bestD then best, bestD = p, d end
        end
      end
    end
    if best or curOK then break end
  end
  -- keep the point you're walking to until you reach it or the objective changes
  local p = curOK and cur.p or best
  if not p then self.hunt = nil return nil end
  self.hunt = { key = p.key, obj = ob.key, p = p }
  local ho = self.huntObj
  local to = DR.CREDIT_TO[DR.OpenKind(ho)] -- #1439: a hand-in or a talk is no hunt
  local mob = self:NpcName(p.npc) or (to and "its place" or "mob")
  -- q: the quest you're fighting for, else the step's; the window treats another quest's hunt as an errand
  local q = (self.huntActive and a and a.q) or (s and s.q)
  -- the objective row while this is an errand: with the drop rate and kills left (#47)
  local act = format("%s %s \194\183 %s %d/%d", to or "Kill", mob, ob.label, ob.have, ob.need)
  local full, tip = act, nil
  if q and ho and ho.o and ho.o.type == "item" then
    local e = self:DropInfo(q, ho)
    if e.p then full = format("%s \194\183 %s \194\183 ~%d left", act, fmtRate(e, true), e.killsLeft) end
    if e.dry then full = full .. " \194\183 dry " .. e.dry end
    tip = self:ObjectiveLine(q, ho).tip
  end
  -- new #129: the rare that drops it too: the radar still watches it (a sighting takes NOW as "Seen: <name>")
  if type(alsoNamed) == "table" and #alsoNamed > 0 then
    local names = {}
    for _, id in ipairs(alsoNamed) do
      local c = R:Info(id)
      if c and c.name then names[#names + 1] = c.name .. (c.rare and " (rare)" or "") end
    end
    if #names > 0 then
      tip = tip or { { title = format("%s %d/%d", ob.label, ob.have, ob.need) } }
      tip[#tip + 1] = { "If you see it", table.concat(names, ", ") .. " drops it too" }
    end
  end
  local head = (to or "Hunt") .. ": " .. mob
  return { map = map, x = p.x, y = p.y, prio = 55, kind = "hunt", key = "hunt:" .. p.key, q = q,
    title = format("%s (%s %d/%d)", head, ob.label, ob.have, ob.need), head = head,
    act = full, actShort = full ~= act and { act } or nil, actTip = tip,
    oq = ho and ho.q, oi = ho and ho.i } -- new #129: its objective (Nav:HoldLive drops the hunt once it is done)
end

-- The step's version 2 hunt area: DR.Router:Area(step) when the router is
-- loaded, else route.areas[step.area]; nil for version 1 routes.
local function routerOn() return DR.RouterOn and DR.RouterOn() end
local function v2Area(route, s)
  if type(s) ~= "table" then return nil end
  local R = routerOn()
  if R and R.Area then
    local ok, a = pcall(R.Area, R, s)
    if ok and type(a) == "table" then return a end
  end
  if type(route) == "table" and route.version == 2 and s.area and type(route.areas) == "table" then
    local a = route.areas[s.area]
    if type(a) == "table" then return a end
  end
  return nil
end

function Live:TickHuntArea(ob, map, px, py, now)
  local s = self.step
  local area = v2Area(self.route, s)
  local pts = area and area.pts
  if type(pts) ~= "table" or #pts == 0 or (area.map or s.map) ~= map then return nil end
  local x, y = px / 100, py / 100
  local okey = "area:" .. tostring(s.area)
  local cur = self.hunt
  local pick, pickK
  for k, pt in ipairs(pts) do
    local tx, ty = tonumber(pt[1] or pt.x), tonumber(pt[2] or pt.y)
    local d = tx and ty and dist01(map, x, y, tx / 100, ty / 100)
    if d then
      local key = okey .. ":" .. k
      if not self:HuntSkip(key, map, tx, ty, area.mobs, d, now) and d > Live.ObjectiveK.HUNT_NEAR then
        if cur and cur.obj == okey and cur.key == key then pick, pickK = { x = tx, y = ty, key = key }, k break end
        if not pick then pick, pickK = { x = tx, y = ty, key = key }, k end
      end
    end
  end
  if not pick then return nil end
  self.hunt = { key = pick.key, obj = okey, p = pick }
  local mob = type(area.mobs) == "table" and area.mobs[1] and self:NpcName(area.mobs[1])
  local ho = self.huntObj
  local to = DR.CREDIT_TO[DR.OpenKind(ho)]
  return { map = map, x = pick.x, y = pick.y, prio = 55, kind = "hunt", key = "hunt:" .. pick.key, q = s.q,
    title = format("%s: %s (%s %d/%d)", to or "Hunt", mob or (to and "its place" or "mob"), ob.label, ob.have, ob.need),
    oq = ho and ho.q, oi = ho and ho.i } -- new #129
end

-- #153: the locals the later parts of Live use (each re-localizes them from Live._)
Live._.routerOn, Live._.v2Area = routerOn, v2Area
