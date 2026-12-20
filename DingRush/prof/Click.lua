-- Craft, part 6/8 (#153): the row click (#51), the bag keeps, quest items you make (#160), smelting recipes.
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
-- #153: the earlier parts' locals (Craft._)
local K = Craft.K
local DOT, TIMES, LINE = Craft._.DOT, Craft._.TIMES, Craft._.LINE
local LINE_NAME, GATHER, NEXT_RANK, num = Craft._.LINE_NAME, Craft._.GATHER, Craft._.NEXT_RANK, Craft._.num
local NF, money, itemName, count = Craft._.NF, Craft._.money, Craft._.itemName, Craft._.count
local knownSpell, mapName, yardsTo, PCallJ = Craft._.knownSpell, Craft._.mapName, Craft._.yardsTo, Craft._.PCallJ
local Pause, unitPrices, naowhEntries = Craft._.Pause, Craft._.unitPrices, Craft._.naowhEntries
local naowhReagents, plannable = Craft._.naowhReagents, Craft._.plannable
local fmtYd, routeStops, recipeName = Craft._.fmtYd, Craft._.routeStops, Craft._.recipeName
local patternName = Craft._.patternName
-- Click a profession row to go there (#51). DR.Craft:Click(p, side, ahead, myLevel, shift): the row's target (adv.go: the
-- pattern vendor, trainer, water, next confirmed node or the station a recipe needs) becomes Live's waypoint (kind "prof",
-- K.GO_PRIO); a second click, arriving, learning it or K.GO_SEC clear it. Shift-click lists every source in chat.
local STATION = { Blacksmithing = "Anvil" } -- when the scan didn't record the recipe's requirement
local LIST_MAX = 10

-- #9: Questie's ZoneDB, else the data plugin's area table (DR.Data.AreaUi, as the router's questie())
local uiOfArea = {}
local function areaUi(area) return DR.Data and DR.Data.AreaUi and DR.Data.AreaUi(area, uiOfArea) or nil end

-- Spawns of the objects named `name` ("Anvil", "Forge", "Mailbox", an ore vein: #29) from QuestieDB: {{map, x, y}},
-- cached. One pass fills every STATION_NAMES entry (the professions tile asks for six every few seconds, #52); a pass
-- that found nothing (QuestieDB not ready yet) is tried again after K.STATION_RETRY s instead of being cached.
local STATION_NAMES = { "Anvil", "Forge", "Cooking Fire", "Campfire", "Bonfire", "Basic Campfire", "Mailbox",
  "Copper Vein", "Tin Vein", "Silver Vein", "Ooze Covered Silver Vein", "Iron Deposit", "Gold Vein", "Mithril Deposit",
  "Truesilver Deposit", "Small Thorium Vein" }
local stationCache, stationEmptyT = {}, nil
function Craft.StationsReset() stationCache, stationEmptyT = {}, nil end -- (tests; #9)
function Craft.Stations(name)
  local c = stationCache[name]
  if c then return c end
  local D = _G.ObjectDB
  if not (D and D.GetAllIds and D.Get) then return {} end
  local now = GetTime and GetTime() or 0
  if stationEmptyT and now - stationEmptyT < K.STATION_RETRY then return {} end
  local want, found = { [name] = {} }, 0
  for _, n in ipairs(STATION_NAMES) do want[n] = want[n] or {} end
  local okI, ids = pcall(D.GetAllIds)
  for _, id in ipairs(okI and type(ids) == "table" and ids or {}) do
    local okN, n = pcall(D.Get, id, "name")
    local out = okN and type(n) == "string" and want[n]
    if out then
      local okS, sp = pcall(D.Get, id, "spawns")
      for area, pts in pairs(okS and type(sp) == "table" and sp or {}) do
        local ui = areaUi(area)
        for _, q in ipairs(ui and type(pts) == "table" and pts or {}) do
          if type(q) == "table" and q[1] and q[2] then
            out[#out + 1] = { map = ui, x = q[1], y = q[2], name = n }
            found = found + 1
          end
        end
      end
    end
  end
  if found == 0 then stationEmptyT = now return want[name] end
  stationEmptyT = nil
  for n, list in pairs(want) do stationCache[n] = list end
  return stationCache[name]
end
function Craft.ResetStations() stationCache, stationEmptyT = {}, nil; uiOfArea = {} end

-- Questie's map: show the NPC (manual pin), or take it off again. pcall: Questie's internals.
local function questieMap()
  local L = _G.QuestieLoader
  if not (type(L) == "table" and L.ImportModule) then return nil end
  local ok, QM = pcall(L.ImportModule, L, "QuestieMap")
  return ok and type(QM) == "table" and type(QM.ShowNPC) == "function" and QM or nil
end
function Craft.QuestieShow(npc, on)
  local QM = npc and questieMap()
  if not QM then return false end
  if on then return (pcall(QM.ShowNPC, QM, npc)) end
  if QM.UnloadManualFrames then pcall(QM.UnloadManualFrames, QM, npc) end
  return true
end

-- A TomTom waypoint of our own (Shift-click without Questie); the arrow's TomTom point is Nav's.
local function tomtomMark(map, x, y, title)
  local tt = _G.TomTom
  if not (map and x and y) then return false end
  if not (type(tt) == "table" and tt.AddWaypoint) then -- #1035: no TomTom: the game's waypoint, the player's choice over the step's pin
    if not (C_Map and C_Map.CanSetUserWaypointOnMap and C_Map.SetUserWaypoint and UiMapPoint) then return false end
    local okC, can = pcall(C_Map.CanSetUserWaypointOnMap, map)
    if not (okC and can) then return false end
    if not pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(map, x / 100, y / 100)) then return false end
    if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
    if DR.Nav then DR.Nav.pin = nil end -- not ours to clear; the next step change places ours again
    return true
  end
  if Craft.tomUid and tt.RemoveWaypoint then pcall(tt.RemoveWaypoint, tt, Craft.tomUid) end
  local ok, uid = pcall(tt.AddWaypoint, tt, map, x / 100, y / 100, { title = title, persistent = false, minimap = true,
    world = true, crazy = false, silent = true, from = "DingRush" })
  Craft.tomUid = ok and type(uid) == "table" and uid or nil
  return Craft.tomUid ~= nil
end

local function shopText(go)
  local parts = {}
  for _, s in ipairs(go.shop or {}) do
    parts[#parts + 1] = format("%s %s%d (%s)", itemName(s.item) or ("item " .. tostring(s.item)), TIMES, s.count, money(s.each))
  end
  local head = format("Craft %s%s", tostring(go.what or "it"), go.count and format(" %s%d", TIMES, go.count) or "")
    -- #109: what no source covers (the row counts only what the sources give)
  local miss = {}
  for _, s in ipairs(go.short or {}) do
    miss[#miss + 1] = format("%s %s%d", itemName(s.item) or ("item " .. tostring(s.item)), TIMES, s.n or 0)
  end
  local tail = #miss > 0 and ("; no source here for " .. table.concat(miss, ", ")) or ""
  if not go.shop then return head .. (go.needMats and ": materials missing (hover the row)" or ": nowhere to go, craft it anywhere") .. tail end
  if #parts == 0 then
    if #miss > 0 then return head .. ": the rest needs " .. table.concat(miss, ", ") .. ", no source here" end
    return head .. ": all materials in your bags or bank"
  end
  return head .. ": buy " .. table.concat(parts, ", ") .. tail
end

-- The recipe's station ("Anvil") from the scan's requirements, else the profession's default.
local function stationFor(prof, recipe)
  local book = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes[prof]
  local r = recipe and type(book) == "table" and type(book.recipes) == "table" and book.recipes[recipe]
  if type(r) == "table" and type(r.tools) == "table" then
    for _, n in ipairs(r.tools) do if n == "Anvil" or n == "Forge" then return n end end
    return nil
  end
  return STATION[prof]
end
Craft.StationFor = stationFor -- the UI (#52): a craft is actionable only at its station

-- What the row's click goes to: wp = {map, x, y, prio, kind, key, title, head, act}, the source
-- {npc, name}, the chat line; or nil and the chat line saying why there's nowhere to go.
function Craft:Target(p, adv, ahead, myLevel)
  local go = type(adv) == "table" and adv.go or nil
  local nr = NEXT_RANK[p.max]
  if nr and Craft.RankSource(p.name, p.max) then nr = nil end -- #83: no trainer for a book or quest rank
  local gt = nr and Craft.RankGate and Craft.RankGate(p, myLevel) -- #109: no trainer arrow while the level holds the rank back
  if not go and nr and p.rank >= nr[2] and not (gt and gt.gated) then go = { kind = "trainer", what = nr[1] .. " " .. p.name, rankMax = p.max } end
  if not go then return nil, format("%s: nothing to go to for this row", p.name) end
  local k = go.kind
  if k == "vendor" or k == "trainer" or k == "quest" then
    local pick
    local src = go.src
    if not src and k == "trainer" then
      -- #101: a trainer that teaches the rank or the recipe
      local want = go.rankMax and Craft.RankWant(p.name, go.rankMax + 75)
        or (go.recipe and Craft.RecipeWant({ id = go.recipe, name = go.what }, p.name)) or nil
      pick = Craft.PickSource(Craft.TrainersFor(p.name, want), { ahead = ahead, myLevel = myLevel, want = want })
      src = pick and pick.src
    end
    if not (src and src.map and src.x and src.y) then
      return nil, format("%s: %s", tostring(go.what or p.name),
        src and (tostring(src.name) .. " has no known position") or ("no " .. (k == "trainer" and "trainer" or "vendor") .. " known"))
    end
    local name = tostring(src.name or (k == "trainer" and "the trainer" or "the vendor"))
    local head, act
    if k == "vendor" then
      head = format("Buy %s: %s", (go.word or Craft.Word(p.name)):lower(), name)
      act = format("Talk to %s: buy %s", name, tostring(go.what))
    elseif k == "quest" then
      head = format("Quest: %s", name)
      act = format("Talk to %s: take the %s quest", name, tostring(go.what))
    else
      head = format("Train: %s", name)
      act = format("Talk to %s: train %s", name, tostring(go.what or p.name))
    end
    local wp = { map = src.map, x = src.x, y = src.y, prio = K.GO_PRIO, kind = "prof",
      key = format("prof:%s:%s", p.name, tostring(src.npc or name)), title = head, head = head, act = act }
    return wp, format("Heading to %s for %s", name, tostring(go.what or p.name)), src
  elseif k == "place" then -- #109: a "mats" row's step: the banker or the mailbox
    local src = go.src
    if not (src and src.map and src.x and src.y) then return nil, tostring(go.what or p.name) end
    local head = format("%s: %s", tostring(go.what or "Mats"):gsub("^%l", string.upper), tostring(src.name))
    local wp = { map = src.map, x = src.x, y = src.y, prio = K.GO_PRIO, kind = "prof",
      key = format("prof:%s:place:%d:%.1f:%.1f", p.name, src.map, src.x, src.y), title = head, head = head,
      act = tostring(go.what or "") }
    return wp, format("Heading to %s: %s", tostring(src.name), tostring(go.what or "")), src
  elseif k == "fish" then
    local F = DR.Fishing
    -- #80: the spot to fish now or ahead, else the next water on the route, else the nearest
    local okP, spot, where = pcall(function() if F and F.Target then return F:Target() end end)
    if not (okP and spot) then return nil, "Fishing: no known water near the route yet (cast once at any water to remember it)" end
    local place = tostring(where or "the water")
    local text = adv.text and (adv.text:gsub("|T.-|t%s*", "")) or nil
    local what = text and text:match("^(.-) \194\183 ") or text or "Fish"
    local head = "Fish: " .. place
    local wp = { map = spot.map, x = spot.x, y = spot.y, prio = K.GO_PRIO, kind = "prof",
      key = format("prof:Fishing:%d:%.1f:%.1f", spot.map, spot.x, spot.y), title = head, head = head, act = what }
    return wp, format("Heading to %s to fish", place)
  elseif k == "node" then
    local L = DR.Live
    local okN, node, hint = false, nil, nil
    if L and L.NodeTarget then okN, node, hint = pcall(L.NodeTarget, L, p.name) end
    if not (okN and node) then
      if okN and hint then
        return nil, format("%s: possible %s %s away (not confirmed): hover the yellow dot on the minimap", p.name,
          tostring(hint.name), fmtYd(hint.d or 0))
      end
            -- #90: no node near you: the best place on this map (Gather.lua's last result), unless you are among its spots
      local Gt = DR.Gather
      local wr = Gt and Gt.Last and Gt.Last(p.name, (DR.Pos()))
      local okP, pw = false, nil
      if wr and Gt.Target then okP, pw = pcall(Gt.Target, wr) end
      if okP and type(pw) == "table" then
        local d = yardsTo(pw.map, pw.x, pw.y)
        if not (d and d <= (pw.arrive or K.GO_ARRIVE_YD)) then
          pw.prio, pw.kind = K.GO_PRIO, "prof"
          return pw, pw.said or pw.act
        end
      end
      return nil, format("%s: no confirmed node near you (hover the yellow dots on the minimap)", p.name)
    end
    local head = format("%s: %s", node.verb, tostring(node.name))
    local wp = { map = node.map, x = node.x, y = node.y, prio = K.GO_PRIO, kind = "prof", key = "prof:" .. p.name .. ":" .. node.key,
      title = head, head = head, act = format("%s the %s \194\183 %s (%s)", node.verb, tostring(node.name), tostring(node.why), node.skill) }
    return wp, format("Heading to the %s (%s)", tostring(node.name), fmtYd(node.d or 0))
  elseif k == "craft" then
    local st = stationFor(p.name, go.recipe)
    if st then
      local best, bestD
      for _, s in ipairs(Craft.Stations(st)) do
        local d = yardsTo(s.map, s.x, s.y)
        if d and (not bestD or d < bestD) then best, bestD = s, d end
      end
      if best and bestD > K.STATION_YD then
        local zone = mapName(best.map)
        local head = format("%s: %s", st, zone or "nearest")
        local wp = { map = best.map, x = best.x, y = best.y, prio = K.GO_PRIO, kind = "prof",
          key = format("prof:%s:%s:%d:%.1f:%.1f", p.name, st, best.map, best.x, best.y), title = head, head = head,
          act = format("Craft %s %s%d at the %s", tostring(go.what), TIMES, go.count or 1, st:lower()) }
        return wp, format("Heading to the %s%s (%s) to craft %s", st:lower(), zone and (" in " .. zone) or "", fmtYd(bestD),
          tostring(go.what))
      end
    end
    return nil, shopText(go)
  end
  return nil, format("%s: nothing to go to for this row", p.name)
end

function Craft:ClearGo(why)
  local g = self.go
  self.go = nil
  if g and g.npc then Craft.QuestieShow(g.npc, false) end
  if g and why and DR.Print then DR.Print(format("%s: %s - the arrow is back on the route", tostring(g.head or g.prof), why)) end
end

-- #115: has the clicked target's purpose happened? "learned" / "trained" / "bought", or nil. Craft:Waypoint clears
-- the arrow on it; a promoted profession row (Setup.lua) ends on it. "bought" needs more of go.item in the bags than at
-- the click (opening and closing the vendor's window is not a purchase).
function Craft.GoDone(g)
  if type(g) ~= "table" then return nil end
  if g.recipe then
    local okS, known = false, nil
    if IsPlayerSpell then okS, known = pcall(IsPlayerSpell, g.recipe) end
    if okS and DR.Plain(known) == true then return "learned" end
    local book = type(DingRushLog) == "table" and type(DingRushLog.recipes) == "table" and DingRushLog.recipes[g.prof]
    local r = type(book) == "table" and type(book.recipes) == "table" and book.recipes[g.recipe]
    if type(r) == "table" and r.learned ~= false and (num(book.t) or 0) >= (g.wall or 0) then return "learned" end
  end
  if g.rankMax and DR.UI and DR.UI.ReadProfessions then
    local ok, list = pcall(DR.UI.ReadProfessions)
    for _, q in ipairs(ok and type(list) == "table" and list or {}) do
      if q.name == g.prof and (q.max or 0) > g.rankMax then return "trained" end
    end
  end
  if g.item and g.item0 then
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    local ok, n = false, nil
    if f then ok, n = pcall(f, g.item, true) end
    n = ok and num(DR.Plain(n)) or nil
    if n and n > g.item0 then return "bought" end
  end
  return nil
end

-- DR.Craft:Waypoint(map, px, py, now), Live:Tick's hook: the clicked target's waypoint while it holds, else nil.
function Craft:Waypoint(map, px, py, now)
  local g = self.go
  if not g then return nil end
  now = now or (GetTime and GetTime() or 0)
  if now - g.t > K.GO_SEC then self:ClearGo("timed out") return nil end
  if now - (g.checkT or 0) >= K.GO_CHECK_SEC then
    g.checkT = now
    local done = Craft.GoDone(g)
    if done then self:ClearGo(done) return nil end
  end
  local w = g.wp
  local d = map and px and yardsTo(w.map, w.x, w.y)
  if d and d <= (tonumber(w.arrive) or K.GO_ARRIVE_YD) then self:ClearGo("arrived") return nil end -- #90: a place's radius
  return w
end

-- Shift-click: every source in chat, the NPC on Questie's map (else a TomTom waypoint).
function Craft:ListSources(p, adv, ahead, myLevel)
  local go = type(adv) == "table" and adv.go or {}
  local say = DR.Print or print
  local lines, e = {}, nil
  if go.kind == "vendor" or go.kind == "trainer" or go.kind == "quest" then
    if go.recipe then
      local idx = naowhEntries(LINE[p.name])
      e = idx and idx[go.recipe]
    end
    local list = e and Craft.SourceList(e, p.name) or {}
    if #list == 0 and go.kind == "trainer" then -- #101: the rank's trainers
      list = Craft.TrainersFor(p.name, go.rankMax and Craft.RankWant(p.name, go.rankMax + 75) or nil)
    end
    if #list == 0 and go.srcs then list = go.srcs end -- #83: the rank's book vendors or quest givers
    if #list == 0 and go.src then list = { go.src } end
    for _, s in ipairs(list) do lines[#lines + 1] = Craft.SourceText(s) end
  elseif go.kind == "craft" then
    lines[#lines + 1] = shopText(go)
  elseif adv and adv.text then
    lines[#lines + 1] = adv.text
  end
  local how = ""
  if type(e) == "table" and (e.source == "trainer" or e.source == "vendor") then
    how = format(" (%s%s)", e.source, (num(e.cost) or 0) > 0 and (", " .. money(num(e.cost))) or "")
  end
  say(format("%s%s: %s", tostring(go.what or p.name), how,
    #lines == 0 and "no known source" or (#lines .. (#lines == 1 and " source" or " sources"))))
  for i, l in ipairs(lines) do
    if i > LIST_MAX then say(format("  ... and %d more", #lines - LIST_MAX)) break end
    say("  " .. l)
  end
  local wp, _, src = self:Target(p, adv, ahead, myLevel)
  if src and src.npc and Craft.QuestieShow(src.npc, true) then
    say(format("Questie map: %s", tostring(src.name)))
  elseif wp and tomtomMark(wp.map, wp.x, wp.y, wp.title) then
    say(format("Waypoint: %s", tostring(wp.title)))
  end
  return lines
end

-- The row click (the UI). Returns true when the arrow now points at the row's target.
function Craft:Click(p, side, ahead, myLevel, shift)
  if type(p) ~= "table" or not p.name then return false end
  local adv = self:Advise(p, side, ahead, myLevel)
  if shift then
    if DR.RecUI then DR:RecUI("prof-shift", p.name) end -- ui record (#43)
    local row = adv and Craft.Row(adv) -- #109: the row's head, why and step in chat too
    if row and adv.why then (DR.Print or print)(format("%s: %s", p.name, row)) end
    self:ListSources(p, adv, ahead, myLevel)
    return false
  end
  if DR.RecUI then DR:RecUI("prof-click", p.name) end -- ui record (#43)
  local say = DR.Print or print
  local L, Nav = DR.Live, DR.Nav
  local function arrowNow()
    if L and L.Tick then local ok, err = pcall(L.Tick, L); if not ok then DR:Error("prof click", err) end end
    if Nav and Nav.UpdateArrow then Nav:UpdateArrow(true) end
  end
  if self.go and self.go.prof == p.name then -- the same row again: back to the route
    self:ClearGo()
    say("Arrow: back to the route")
    arrowNow()
    return false
  end
  local wp, msg, src = self:Target(p, adv, ahead, myLevel)
  if not wp then
    say(msg)
    return false
  end
  if self.go then self:ClearGo() end
  if L then L.pick, L.pickWp, L.pickPt = nil, nil, nil end -- one clicked target at a time
  local go = adv and adv.go or {}
  local now = GetTime and GetTime() or 0
  self.go = { prof = p.name, t = now, wall = time and time() or 0, checkT = now, wp = wp, head = wp.head,
    npc = src and src.npc, recipe = go.recipe, item = go.item, rankMax = go.rankMax }
  if go.item then -- #115: how many are in the bags now: "bought" is more
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    local okC, n0 = false, nil
    if f then okC, n0 = pcall(f, go.item, true) end
    self.go.item0 = okC and num(DR.Plain(n0)) or 0
  end
  if src and src.npc then Craft.QuestieShow(src.npc, true) end
  arrowNow()
  say(msg .. " - click the row again for the route's arrow")
  return true
end

-- Learned it at the trainer or from the pattern: the next check clears the arrow at once.
for _, e in ipairs({ "LEARNED_SPELL_IN_TAB", "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED", "TRADE_SKILL_LIST_UPDATE",
  "TRAINER_UPDATE", "TRAINER_CLOSED" }) do
  DR:On(e, DR.Safe("craft go " .. e, function() if Craft.go then Craft.go.checkT = 0 end end))
end

Craft._.stationFor = stationFor
