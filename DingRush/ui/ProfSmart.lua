-- UI, part 8b (#153): the smart display: which profession rows matter here, the refresh, clicks and opening.
local _, DR = ...
local UI = DR.UI
local format, floor, max, min = string.format, math.floor, math.max, math.min
local DOT, settings = UI._.DOT, UI._.settings
-- the earlier parts' locals (UI._)
local PROF_BAR_W, rankGated, nextRank = UI._.PROF_BAR_W, UI._.rankGated, UI._.nextRank
-- Smart display (#52): which profession rows matter here and now.
local K = {
  PROF_HOLD_SEC = 30,  -- a row stays this long after it stops mattering (no flicker)
  PROF_GAIN_SEC = 120,  -- a skill-up keeps its row this long
  STATION_YD = 30,  -- a forge or an anvil this close
  FIRE_YD = 20,  -- a cooking fire this close
  WATER_YD = 60,  -- known fishing water this close
  FISH_SOON_YD = 150,  -- the water the fishing advice picked is this close: on the way there
  SOURCE_YD = 40,  -- the profession's trainer or the row's vendor this close
  FIRE_MERGE_YD = 10,  -- learned fires closer than this are one
}
UI.ProfK = K
local SOURCE_CACHE_SEC = 30
local FIRES_MAX = 200
local GATHER_PROF = { Mining = true, Herbalism = true, Skinning = true }
local FIRE_NAMES = { "Cooking Fire", "Campfire", "Bonfire", "Basic Campfire" } -- QuestieDB object names
local PROF_MODES = { "smart", "always", "never" }
local MODE_LABEL = { smart = "Smart", always = "Always", never = "Never" }
-- Left-click opens the profession's window: C_TradeSkillUI.OpenTradeSkill(skill line), else a
-- secure button that casts the spell that opens it. Herbalism, Skinning and Fishing have none.
local PROF_SPELL = { Mining = "Smelting", Blacksmithing = "Blacksmithing", Tailoring = "Tailoring",
  Enchanting = "Enchanting", Engineering = "Engineering", Alchemy = "Alchemy", Leatherworking = "Leatherworking",
  Cooking = "Cooking", ["First Aid"] = "First Aid" }
local PROF_LINE_ID = { Mining = 186, Blacksmithing = 164, Tailoring = 197, Enchanting = 333, Engineering = 202,
  Alchemy = 171, Leatherworking = 165, Cooking = 185, ["First Aid"] = 129 }
UI.PROF_SPELL, UI.PROF_HOLD_SEC, UI.PROF_GAIN_SEC = PROF_SPELL, K.PROF_HOLD_SEC, K.PROF_GAIN_SEC

-- Per character, in DingRushDB.settings.profVis[<character>]: {smart = true (default),
-- urgent = false (nothing matters: show the most urgent row), mode = {[profession] = "always" |
-- "never"} (missing: smart)}.
function UI.ProfVis()
  local s = settings()
  if type(s.profVis) ~= "table" then s.profVis = {} end
  local key = DR.CharKey and DR.CharKey() or "?"
  local v = s.profVis[key]
  if type(v) ~= "table" then v = {}; s.profVis[key] = v end
  if v.smart == nil then v.smart = true end
  if type(v.mode) ~= "table" then v.mode = {} end
  return v
end

function UI.ProfMode(name)
  local m = UI.ProfVis().mode[name]
  return (m == "always" or m == "never") and m or "smart"
end

function UI:SetProfMode(name, mode)
  if not name then return end
  if mode ~= "always" and mode ~= "never" then mode = "smart" end
  UI.ProfVis().mode[name] = mode ~= "smart" and mode or nil
  if DR.Craft and DR.Craft.Bump then DR.Craft.Bump() end -- new #109: Craft.Quiet gates the keeps, the tips and the advice
  if DR.RecUI then DR:RecUI("prof-vis", name .. "=" .. mode) end -- ui record (#43)
  DR.Print(format("%s: %s", name, mode == "smart" and "shown when it matters"
    or (mode == "always" and "always shown" or "never shown: no advice, it keeps no mats and gives no merchant tips")))
  self:RefreshProf()
end

function UI:SetProfSmart(on)
  local v = UI.ProfVis()
  v.smart = on and true or false
  if DR.RecUI then DR:RecUI("prof-smart", v.smart and "on" or "off") end
  DR.Print("professions tile: " .. (v.smart and "smart (only the professions that matter here)" or "all professions"))
  self:RefreshProf()
end

function UI:SetProfUrgent(on)
  local v = UI.ProfVis()
  v.urgent = on and true or false
  if DR.RecUI then DR:RecUI("prof-urgent", v.urgent and "on" or "off") end
  self:RefreshProf()
end

local function truthy(fn, ...)
  if type(fn) ~= "function" then return false end
  local ok, v = pcall(fn, ...)
  if not ok then return false end
  v = DR.Plain(v)
  return v ~= nil and v ~= false and v ~= 0
end

-- Yards to the nearest entry of list ({map, x, y}) on map, or nil.
local function nearestYd(list, map)
  local Nav = DR.Nav
  if not (Nav and Nav.Vector and map) then return nil end
  local best
  for _, s in ipairs(type(list) == "table" and list or {}) do
    if type(s) == "table" and s.map == map and s.x and s.y then
      local d = Nav.Vector(s.map, s.x, s.y)
      if d and (not best or d < best) then best = d end
    end
  end
  return best
end

-- The spell-focus check (#52): C_TradeSkillUI.GetRecipeRequirements on a scanned recipe that needs
-- `tool` ("Anvil", "Forge", "Cooking Fire"). true when the client says it's met, else nil (the
-- answer is only fresh while that profession's data is loaded, so "not met" is not trusted).
function UI.FocusMet(tool)
  local T = C_TradeSkillUI
  local books = type(DingRushLog) == "table" and DingRushLog.recipes
  if not (T and T.GetRecipeRequirements and type(books) == "table") then return nil end
  for _, book in pairs(books) do
    for id, r in pairs(type(book) == "table" and type(book.recipes) == "table" and book.recipes or {}) do
      if type(r) == "table" and type(r.tools) == "table" then
        for _, t in ipairs(r.tools) do
          if t == tool then
            local ok, req = pcall(T.GetRecipeRequirements, id)
            for _, q in ipairs(ok and type(req) == "table" and req or {}) do
              if type(q) == "table" and q.name == tool then return DR.Plain(q.met) == true or nil end
            end
            return nil -- one recipe per tool says it
          end
        end
      end
    end
  end
  return nil
end

-- Fires you cooked at (any cooking needs one): DingRushDB.fires = {{map, x, y, n, t}}, account
-- wide, merged within FIRE_MERGE_YD, the newest FIRES_MAX kept. A Cooking skill-up records one.
function UI.LearnFire()
  if type(DingRushDB) ~= "table" then return end
  local map, x, y = DR.Pos()
  if not (map and x and y) then return end
  if type(DingRushDB.fires) ~= "table" then DingRushDB.fires = {} end
  local list = DingRushDB.fires
  local Nav = DR.Nav
  local now = time and time() or 0
  for _, f in ipairs(list) do
    local d = type(f) == "table" and f.map == map and Nav and Nav.Vector and Nav.Vector(f.map, f.x, f.y)
    if d and d <= K.FIRE_MERGE_YD then f.n, f.t = (f.n or 1) + 1, now return end
  end
  list[#list + 1] = { map = map, x = floor(x * 10 + 0.5) / 10, y = floor(y * 10 + 0.5) / 10, n = 1, t = now }
  while #list > FIRES_MAX do table.remove(list, 1) end
end

-- Where a profession's trainers and the row's vendor or trainer stand: {kind, map, x, y}.
local srcCache = {}
function UI.ProfSources(name, adv)
  local now = GetTime()
  local c = srcCache[name]
  local out = {}
  if not (c and now - c.t < SOURCE_CACHE_SEC) then
    local C = DR.Craft
    local ok, list = false, nil
    if C and C.Trainers then ok, list = pcall(C.Trainers, name) end
    c = { t = now, list = ok and type(list) == "table" and list or {} }
    srcCache[name] = c
  end
  for _, s in ipairs(c.list) do out[#out + 1] = s end
  if type(adv) == "table" then
    local v = adv.vendor
    if type(v) == "table" and v.map then out[#out + 1] = { kind = "vendor", map = v.map, x = v.x, y = v.y } end
    local go = type(adv.go) == "table" and adv.go
    local s = go and type(go.src) == "table" and go.src
    if s and s.map then out[#out + 1] = { kind = go.kind == "vendor" and "vendor" or "trainer", map = s.map, x = s.x, y = s.y } end
  end
  return out
end
function UI.ResetProfSources() srcCache = {} end

-- #55: ore you can smelt (itemID -> the bar's skill), for the forge rule
UI.SMELT_ORE = { [2770] = 1, [2771] = 65, [2775] = 75, [2772] = 125, [2776] = 155, [3858] = 175, [7911] = 230,
  [11370] = 230, [10620] = 250 }
-- At a forge Mining matters when there's something to smelt: ore in the bags you have the skill
-- for ("ore"), or a learned Smelting recipe that still gives a skill-up ("smelting"). nil otherwise.
function UI.SmeltWorth(p)
  if type(p) ~= "table" or not p.rank then return nil end
  if C_Item and C_Item.GetItemCount then
    for item, req in pairs(UI.SMELT_ORE) do
      if req <= p.rank then
        local ok, n = pcall(C_Item.GetItemCount, item)
        if ok and type(n) == "number" and n > 0 then return "ore" end
      end
    end
  end
  local C = DR.Craft
  if C and C.Book and C.Chance then
    for _, line in ipairs({ "Mining", "Smelting" }) do
      local ok, book = pcall(C.Book, C, line, p.rank)
      if ok and type(book) == "table" then
        for _, r in ipairs(book) do
          if type(r) == "table" and r.learned then
            local okC, ch = pcall(C.Chance, r, p.rank)
            if okC and type(ch) == "number" and ch > 0 then return "smelting" end
          end
        end
      end
    end
  end
  return nil
end

-- What's around you for the rows: {now, map, resting, city, instance, wild, near = {Forge, Anvil, ["Cooking Fire"],
-- water = yards}, errand, gain, learned, fishing, adv, src, srcMap, gather = {[prof] = Live:GatherInfo / SkinInfo} (#55,
-- wilderness only), smelt = UI.SmeltWorth at a forge}.
function UI.ProfContext(list, now)
  now = now or GetTime()
  local ctx = { now = now, near = {}, errand = {}, gain = UI.profGain or {}, adv = {}, src = {}, srcMap = {}, gather = {} }
  -- #148: a profession learned from the NEXT card's setup list shows its row for a while
  if DR.Setup and DR.Setup.Learned then
    local okL, ln = pcall(DR.Setup.Learned, DR.Setup, now)
    if okL and type(ln) == "table" then ctx.learned = ln end
  end
  ctx.resting = truthy(IsResting)
  ctx.instance = truthy(IsInInstance)
  local map, x, y = DR.Pos()
  ctx.map = map
  local L, C, F, Nav = DR.Live, DR.Craft, DR.Fishing, DR.Nav
  ctx.city = (map and L and type(L.CITY) == "table" and L.CITY[map]) and true or false
  ctx.wild = not (ctx.resting or ctx.city or ctx.instance)
  if map and x and y then
    local function station(tool, yd, names)
      if UI.FocusMet(tool) then ctx.near[tool] = 0 return end
      local best
      for _, n in ipairs(names) do
        local ok, st = false, nil
        if C and C.Stations then ok, st = pcall(C.Stations, n) end
        local d = ok and nearestYd(st, map) or nil
        if d and (not best or d < best) then best = d end
      end
      if tool == "Cooking Fire" then
        local d = nearestYd(type(DingRushDB) == "table" and DingRushDB.fires or nil, map)
        if d and (not best or d < best) then best = d end
      end
      if best and best <= yd then ctx.near[tool] = best end
    end
    station("Forge", K.STATION_YD, { "Forge" })
    station("Anvil", K.STATION_YD, { "Anvil" })
    station("Cooking Fire", K.FIRE_YD, FIRE_NAMES)
    if F and F.Spots then
      local ok, spots = pcall(F.Spots, F, map)
      local d = ok and nearestYd(spots, map) or nil
      if d and d <= K.WATER_YD then ctx.near.water = d end
    end
  end
  -- errands: the arrow's errand (town training, a gathering node, the water, a gear plan) and a
  -- clicked profession target (#51)
  local wp = L and L.GetWaypoint and L:GetWaypoint()
  if type(wp) == "table" then
    if type(wp.prof) == "string" then ctx.errand[wp.prof] = true end
    if wp.kind == "fish" then ctx.errand.Fishing = true end
    local t = L.target
    if wp.kind == "gather" and type(t) == "table" and type(t.prof) == "table" and t.prof.key then
      ctx.errand[t.prof.key] = true
      if type(wp.prof) ~= "string" then ctx.vein = ctx.vein or {}; ctx.vein[t.prof.key] = true end -- #668
    end
  end
  if C and type(C.go) == "table" and C.go.prof then ctx.errand[C.go.prof] = true end
  -- Fishing's advice: the "stop here" offer, a lure or pole to put on, or its water close by
  if F and (F.offered or F.want) then ctx.fishing = true end
  if F and F.Plan and not ctx.fishing then
    local ok, plan = pcall(F.Plan, F)
    if ok and type(plan) == "table" and plan.spot and plan.dHere and plan.dHere <= K.FISH_SOON_YD then ctx.fishing = true end
  end
  -- #55: gathering: what around you still gives a skill-up; Mining at a forge: something to smelt
  for _, p in ipairs(type(list) == "table" and list or {}) do
    if GATHER_PROF[p.name] and L and map and x and y then
      if ctx.wild then
        local ok, info = false, nil
        if p.name == "Skinning" then
          if L.SkinInfo then ok, info = pcall(L.SkinInfo, L, p.rank, p.max, map, x, y, now) end
        elseif L.GatherInfo then
          ok, info = pcall(L.GatherInfo, L, p.name, p.rank, p.max, map, x, y, now)
        end
        if ok and type(info) == "table" then ctx.gather[p.name] = info end
      end
      if p.name == "Mining" and ctx.near.Forge then ctx.smelt = UI.SmeltWorth(p) end
    end
  end
  -- crafting and Cooking: the advice and where its sources stand
  local side = Nav and Nav.route and Nav.route.side
  local myLevel = Nav and Nav.MyLevel and Nav.MyLevel()
  for _, p in ipairs(type(list) == "table" and list or {}) do
    if not GATHER_PROF[p.name] and p.name ~= "Fishing" then
      local adv
      if C and C.Advise then
        local ok, a = pcall(C.Advise, C, p, side, UI.ProfAhead(Nav, p), myLevel)
        adv = ok and type(a) == "table" and a or nil
      end
      ctx.adv[p.name] = adv
      if map and x and y then
        for _, s in ipairs(UI.ProfSources(p.name, adv)) do
          if s.map == map then
            ctx.srcMap[p.name] = true
            local d = Nav and Nav.Vector and s.x and s.y and Nav.Vector(s.map, s.x, s.y)
            if d and d <= K.SOURCE_YD and not ctx.src[p.name] then ctx.src[p.name] = s.kind == "vendor" and "vendor" or "trainer" end
          end
        end
      end
    end
  end
  return ctx
end

-- The row's advice can be done now: a craft with the materials in your bags (at its station when
-- it needs one), its trainer or vendor here or on the way, or "train now". nil otherwise.
function UI.ProfDoable(p, adv, ctx)
  if type(adv) ~= "table" or type(p) ~= "table" then return nil end
  local go = type(adv.go) == "table" and adv.go or {}
  if go.kind == "craft" and p.name ~= "Cooking" then -- Cooking needs a fire: that's the fire rule
    local mats = tonumber(go.mats) or tonumber(adv.mats)
    if mats and mats >= 1 and not go.needMats then
      local C = DR.Craft
      local st = C and C.StationFor and C.StationFor(p.name, go.recipe)
      if not st then return "mats in bags" end
      if ctx and ctx.near and ctx.near[st] then return "mats, at the " .. st:lower() end
    end
  end
  local text = type(adv.text) == "string" and adv.text or ""
  local when = type(adv.vendor) == "table" and adv.vendor.when
  if type(when) ~= "string" then when = text:match(DOT .. "(here)$") or text:match(DOT .. "(on the way)") end
  if when == "here" or (type(when) == "string" and when:find("^on the way")) then
    return (adv.kind == "train" and "trainer " or "vendor ") .. when
  end
  if adv.kind == "train" and text:find(" now$") then return "train now" end
  return nil
end

-- Why a profession row matters now, or nil (pure; ctx from UI.ProfContext, tested headless).
function UI.ProfWhy(p, ctx)
  local name = type(p) == "table" and p.name
  if not (name and type(ctx) == "table") then return nil end
  if ctx.errand and ctx.errand[name] then return "errand" end
  if ctx.learned and ctx.learned[name] then return "just learned" end -- #148
  local g = ctx.gain and ctx.gain[name]
  if g and ctx.now and ctx.now - g < K.PROF_GAIN_SEC then return "skill-up" end
  local near = ctx.near or {}
  if GATHER_PROF[name] then
    -- #55: only where a node type or a beast around you still gives a skill-up ("Tin Vein ×4
    -- nearby (yellow)"); without node data for the map it can't tell: the wilderness counts
    if ctx.wild then
      local info = ctx.gather and ctx.gather[name]
      if type(info) ~= "table" then return "wilderness" end
      if info.why then return info.why end
    end
    if name == "Mining" and near.Forge and ctx.smelt then return "forge" end
    return nil
  end
  if name == "Fishing" then
    if near.water then return "water" end
    if ctx.fishing then return "fishing advice" end
    return nil
  end
  if name == "Cooking" and near["Cooking Fire"] then return "fire" end
  if name == "Blacksmithing" and (near.Anvil or near.Forge) then return near.Anvil and "anvil" or "forge" end
  local src = ctx.src and ctx.src[name]
  if src then return src end
  local adv = ctx.adv and ctx.adv[name]
  if name == "Cooking" then
    -- an inn or a city where its trainer or the recipe's vendor is
    if ctx.resting and ctx.srcMap and ctx.srcMap[name] and type(adv) == "table"
      and (adv.kind == "train" or adv.kind == "pattern") then return "trainer in town" end
    return UI.ProfDoable(p, adv, ctx)
  end
  if ctx.city then return "city" end
  return UI.ProfDoable(p, adv, ctx)
end

-- Next rank due or capped first, then the lowest skill against its cap.
function UI.ProfUrgency(p)
  local nr, rs = nextRank(p)
  if nr and rankGated(p) then nr = nil end -- new #109: a rank the level holds back is not due
  if (nr or rs) and p.rank >= p.max then return 3 end
  if nr and p.rank >= nr[2] then return 2 end
  return 1 + ((p.max or 0) > 0 and (1 - p.rank / p.max) or 0)
end

-- #173: what wakes a quiet row (DR.AdviceQuiet): an errand, a skill-up, just learned, its trainer or vendor in reach
function UI.ProfWakes(why)
  if why == "errand" or why == "just learned" or why == "skill-up" or why == "train now" then return true end
  return type(why) == "string" and (why:find("here$") ~= nil or why:find("on the way", 1, true) ~= nil)
end

-- #173: "Cooking, Fishing: on hold in this zone"
function UI.ProfQuietText(names) return table.concat(names, ", ") .. ": on hold in this zone" end

-- The rows to show, in the usual order: {{p, why}}, then {quiet = {names}}: the smart rows ignored in this zone, as
-- one quiet line (#173). Smart rows stay PROF_HOLD_SEC after they stop mattering (UI.profSeen); Always and Never
-- win; smart mode off shows all but Never.
function UI.ProfVisible(all, ctx)
  local v = UI.ProfVis()
  local now = ctx and ctx.now or GetTime()
  UI.profSeen = UI.profSeen or {}
  local out, quiet = {}, {}
  for _, p in ipairs(all or {}) do
    local mode = UI.ProfMode(p.name)
    local why
    if mode == "always" then why = "always"
    elseif mode == "never" then why = nil
    elseif not v.smart then why = "all"
    else
      why = UI.ProfWhy(p, ctx)
      local seen = UI.profSeen[p.name]
      if why then UI.profSeen[p.name] = { t = now, why = why }
      elseif seen and now - seen.t < K.PROF_HOLD_SEC then why = seen.why end
      local key = "craft:" .. tostring(p.name)
      if why and DR.AdviceQuiet and DR.AdviceQuiet(key) then
        local veinOnly = GATHER_PROF[p.name] and (why == "skill-up" or (why == "errand" and ctx and ctx.vein and ctx.vein[p.name]))
        if UI.ProfWakes(why) and not veinOnly then DR.AdviceWake(key) else quiet[#quiet + 1], why = p.name, nil end
      end
    end
    if why then out[#out + 1] = { p = p, why = why } end
  end
  if #quiet > 0 then out[#out + 1] = { quiet = quiet } end
  if #out == 0 and v.smart and v.urgent then
    local best, bestU
    for _, p in ipairs(all or {}) do
      if UI.ProfMode(p.name) ~= "never" then
        local u = UI.ProfUrgency(p)
        if not bestU or u > bestU then best, bestU = p, u end
      end
    end
    if best then out[1] = { p = best, why = "most urgent" } end
  end
  return out
end

-- A skill that went up: its row shows for PROF_GAIN_SEC; a Cooking skill-up marks a fire here.
function UI:NoteProfGains(all, now)
  self.profRank = self.profRank or {}
  UI.profGain = UI.profGain or {}
  for _, p in ipairs(all or {}) do
    local old = self.profRank[p.name]
    if old and p.rank > old then
      UI.profGain[p.name] = now
      if p.name == "Cooking" then
        local ok, err = pcall(UI.LearnFire)
        if not ok then DR:Error("prof fire", err) end
      end
    end
    self.profRank[p.name] = p.rank
  end
end

-- The professions tile shows or hides as a whole (/dr prof on | off); smart mode also hides it
-- while no row matters (#52).
function UI:ShowProf(on)
  self.profShown = on and true or false
  if self.profTile then self.profTile:SetShown(self.profShown) end
  self:LayoutTiles()
  self:RefreshProf()
end

function UI:RefreshProf()
  if not self.profRows then return end
  if not self.profShown then
    self.profNames = {}
    self:ApplyProfButtons()
    return
  end
  local all = UI.ReadProfessions()
  local now = GetTime()
  self:NoteProfGains(all, now)
  local ctx = UI.ProfContext(all, now)
  self.profCtx = ctx
  local vis = UI.ProfVisible(all, ctx)
  local smart = UI.ProfVis().smart
  -- nothing to show: the tile goes (smart mode off with no profession at all keeps "no professions")
  local empty = #vis == 0 and not (not smart and #all == 0)
  local tile = self.profTile
  if tile and tile:IsShown() == empty then
    tile:SetShown(not empty)
    self:LayoutTiles()
  end
  self.profLast, self.profNames = {}, {}
  if empty then
    self:ApplyProfButtons()
    return
  end
  local Nav = DR.Nav
  local side = Nav and Nav.route and Nav.route.side
  local myLevel = Nav and Nav.MyLevel and Nav.MyLevel()
  local want, names = {}, {}
  for k, r in ipairs(self.profRows) do
    UI.Slice() -- #234: when the window is refreshed in slices
    local e = vis[k]
    local p = e and e.p
    if p then
      local ahead = UI.ProfAhead(Nav, p)
      local b = UI.ProfBar(p, side, ahead, myLevel)
      r.side, r.ahead, r.myLevel, r.why = side, ahead, myLevel, e.why
      r.bar:SetMinMaxValues(0, b.max)
      r.bar:SetValue(b.value)
      r.bar:SetStatusBarColor(b.color[1], b.color[2], b.color[3])
      r.bar:Show()
      for _, which in ipairs({ "rankTick", "goalTick" }) do
        local v, t = b[which], r[which]
        if v then
          t:ClearAllPoints()
          t:SetPoint("CENTER", r.bar, "LEFT", PROF_BAR_W * v / b.max, 0)
          t:Show()
        else
          t:Hide()
        end
      end
      r.icon:SetTexture(p.icon)
      r.icon:Show()
      local lines = r.wrapText == b.short and r.wrapLines or nil
      if not lines then -- measured once per text
        local fs = r.label
        lines = UI.WrapText(b.short, PROF_BAR_W, function(t)
          fs:SetText(t)
          if t == "" then return 0 end
          local w = fs.GetUnboundedStringWidth and fs:GetUnboundedStringWidth()
          return type(w) == "number" and w or nil
        end)
        r.wrapText, r.wrapLines = b.short, lines
      end
      r.label:SetText(lines[1] or "")
      r.label2:SetText(lines[2] or "")
      r.p, r.note, r.quiet = p, b.long or b.note, nil
      self.profLast[k] = b.label
      self.profNames[#self.profNames + 1] = p.name
      want[#want + 1], names[#names + 1] = #lines, p.name
    else
      r.bar:Hide()
      r.icon:Hide()
      r.p, r.note, r.wrapText, r.wrapLines, r.why = nil, nil, nil, nil, nil
      r.quiet = e and e.quiet or nil -- #712: its hover and click
      if r.quiet then -- #173: the rows ignored in this zone, one quiet line
        r.label:SetText("|cff808080" .. UI.ProfQuietText(e.quiet) .. "|r")
        want[#want + 1], names[#names + 1] = 1, "quiet"
      else
        r.label:SetText(k == 1 and "|cff808080no professions|r" or "")
      end
      r.label2:SetText("")
    end
  end
  if #want == 0 then want[1] = 1 end -- the "no professions" row
  self:ProfLayout(want, table.concat(names, "\n"))
  self:ApplyProfButtons()
end

-- The hover's last line: what the clicks on the row do (#51, #52).
function UI.ProfClickHint(p)
  local go = DR.Craft and DR.Craft.go
  local back = go and p and go.prof == p.name
  if p and PROF_SPELL[p.name] then
    return "Click: open" .. DOT .. "Right-click: options, " .. (back and "back to the route" or "go to source")
  end
  return (back and "Click: back to the route" or "Click: go there") .. DOT .. "Right-click: options"
end

-- Hover over a row: name and skill, the note, Craft's lines, why it shows, the click hint.
function UI:ProfTooltip(r, owner)
  if GameTooltip and r and r.quiet then return self:ProfQuietTooltip(r, owner) end
  if not (GameTooltip and r and r.p) then return end
  GameTooltip:SetOwner(owner or r.hover, "ANCHOR_TOP")
  DR.Tip.Title(GameTooltip, format("%s %d/%d", r.p.name, r.p.rank, r.p.max))
  if r.note and r.note ~= "" then DR.Tip.Note(GameTooltip, r.note) end
  if DR.Craft then pcall(DR.Craft.Tooltip, DR.Craft, GameTooltip, r.p, r.side, r.ahead, r.myLevel) end
  DR.Tip.Gap(GameTooltip)
  if r.why and r.why ~= "all" then DR.Tip.Row(GameTooltip, "Shown", tostring(r.why), DR.Tip.GREY) end
  DR.Tip.Note(GameTooltip, UI.ProfClickHint(r.p), { 0.55, 0.75, 1 })
  GameTooltip:Show()
end

-- #712: hover over the quiet line: why each row is on hold, and the click
function UI:ProfQuietTooltip(r, owner)
  GameTooltip:SetOwner(owner or r.hover, "ANCHOR_TOP")
  DR.Tip.Title(GameTooltip, "On hold in this zone")
  for _, name in ipairs(r.quiet) do
    local e = DR.adviceIgn and DR.adviceIgn["craft:" .. tostring(name)]
    DR.Tip.Row(GameTooltip, tostring(name), format("ignored %d times in this zone", e and e.n or DR.ADVICE_QUIET_N), DR.Tip.GREY)
  end
  DR.Tip.Note(GameTooltip, "Back by itself with a skill-up, its trainer or vendor in reach, or a new zone", DR.Tip.NOTE)
  DR.Tip.Gap(GameTooltip)
  DR.Tip.Note(GameTooltip, "Click: show again", { 0.55, 0.75, 1 })
  GameTooltip:Show()
end

-- #712: click on the quiet line: its rows come back until ignored ADVICE_QUIET_N times again
function UI:ProfWakeQuiet(r)
  if not (r and r.quiet) then return end
  for _, name in ipairs(r.quiet) do DR.AdviceWake("craft:" .. tostring(name)) end
  if DR.RecUI then DR:RecUI("prof-wake", table.concat(r.quiet, ",")) end -- ui record (#43)
  if GameTooltip then GameTooltip:Hide() end
  self:RefreshProf()
end

-- The #51 action on a row: the arrow to its source (again: back to the route), or with list =
-- true every source in chat.
function UI:ProfGo(r, list)
  if not (r and r.p and DR.Craft and DR.Craft.Click) then return end
  DR.Craft:Click(r.p, r.side, r.ahead, r.myLevel, list and true or false)
  if not list then self:Refresh() end
end

-- Click on a row (#52): left opens the profession's window (no window: go to the source, #51),
-- Shift-left lists the sources, right the menu.
function UI:ProfClick(r, button)
  if button == "RightButton" then return self:ShowProfMenu(r) end
  if r and r.quiet then return self:ProfWakeQuiet(r) end
  if not (r and r.p) then return end
  if IsShiftKeyDown and IsShiftKeyDown() then return self:ProfGo(r, true) end
  if not PROF_SPELL[r.p.name] then return self:ProfGo(r, false) end
  self:ProfOpen(r.p)
end

-- Is a window open for a profession? (the tradeskill frame of either UI)
local function tradeWindowShown()
  for _, n in ipairs({ "ProfessionsFrame", "TradeSkillFrame", "CraftFrame" }) do
    local f = _G[n]
    if type(f) == "table" and f.IsShown and truthy(f.IsShown, f) then return true end
  end
  return false
end

-- C_TradeSkillUI.OpenTradeSkill(skill line), pcall'd: true opened, false failed, nil no such API.
function UI.OpenTradeSkill(p)
  local T = C_TradeSkillUI
  local line = p and (PROF_LINE_ID[p.name] or p.line)
  if not (T and type(T.OpenTradeSkill) == "function" and line) then return nil end
  local ok, res = pcall(T.OpenTradeSkill, line)
  if not ok then return false end
  res = DR.Plain(res)
  if res == false then return false end
  return true, res == nil -- opened (second value: the client didn't say; check the window)
end

-- The secure spell buttons stand in when the window can't be opened from a plain click.
function UI.ProfSecure()
  local T = C_TradeSkillUI
  return settings().profOpenSecure == true or not (T and type(T.OpenTradeSkill) == "function")
end

function UI:ProfOpen(p)
  if DR.RecUI then DR:RecUI("prof-open", p.name) end -- ui record (#43)
  if UI.ProfSecure() then
    -- the secure button covers the row out of combat; this plain click only lands in combat
    -- (or before the button exists)
    if InCombatLockdown and InCombatLockdown() then
      DR.Print(format("%s: the window opens from here out of combat", p.name))
    else
      self:ApplyProfButtons()
      DR.Print(format("%s: click the row again to open it", p.name))
    end
    return false
  end
  local ok, unsure = UI.OpenTradeSkill(p)
  if ok and unsure and C_Timer then
    C_Timer.After(0.5, DR.Safe("prof open check", function()
      if not tradeWindowShown() then UI:ProfOpenFailed(p) end
    end))
  elseif not ok then
    self:ProfOpenFailed(p)
  end
  return ok and true or false
end

-- The plain call didn't open it: from now on a secure button casts the spell (saved).
function UI:ProfOpenFailed(p)
  settings().profOpenSecure = true
  self:ApplyProfButtons()
  DR.Print(format("%s: the window didn't open from a plain click; click the row again (it casts %s now)",
    p.name, tostring(PROF_SPELL[p.name])))
end

-- #153: the locals the later parts use (UI._)
UI._.PROF_MODES, UI._.MODE_LABEL, UI._.PROF_SPELL = PROF_MODES, MODE_LABEL, PROF_SPELL
