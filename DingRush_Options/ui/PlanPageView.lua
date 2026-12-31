-- PlanPage, part 4/5 (#153): the plan page's step lines: icons, colours, groups, loops, dungeon and outline lines.
local DR = DingRush
local PP = DR.PlanPage
local format, tostring, tonumber, type, pairs, ipairs, pcall = string.format, tostring, tonumber, type, pairs, ipairs, pcall
local floor, max = math.floor, math.max
-- #153: the earlier parts' locals (PP._)
local DOT, zone, titleOf, mobName = PP._.DOT, PP._.zone, PP._.titleOf, PP._.mobName
-- The stay rows' actions (#116): the current stay's hub loops, a stay ahead's Atlas actions (plan.atlas.seq): {text, icon,
-- right (its time), indent, font}. Quest names by difficulty (#121), dungeons deep blue, raids purple. Times: a step's
-- work (sec less leg), its leg only while V6.LegHolds says so, a node step's minutes, an action's sec.
PP.ICON = {
  ACCEPT = "Interface\\GossipFrame\\AvailableQuestIcon", TURNIN = "Interface\\GossipFrame\\ActiveQuestIcon",
  kill = "Interface\\TargetingFrame\\UI-RaidTargetingIcon_8", loot = "Interface\\Icons\\INV_Misc_Bag_10",
  click = "Interface\\Icons\\INV_Misc_Gear_01", use = "Interface\\Icons\\INV_Misc_Gear_01",
  collect = "Interface\\Icons\\INV_Misc_Note_01", go = "Interface\\Icons\\INV_Boots_01",
  deliver = "Interface\\GossipFrame\\ActiveQuestIcon",
  walk = "Interface\\Icons\\INV_Boots_01", mount = "Interface\\Icons\\Ability_Mount_RidingHorse",
  flight = "Interface\\Minimap\\Tracking\\FlightMaster", wyvern = "Interface\\Icons\\Ability_Hunter_Pet_WindSerpent",
  bat = "Interface\\Icons\\Ability_Hunter_Pet_Bat", zeppelin = "Interface\\Icons\\INV_Misc_Gear_03", boat ="Interface\\Icons\\INV_Misc_Spyglass_03",
  hearth = "Interface\\Icons\\INV_Misc_Rune_01", portal = "Interface\\Icons\\Spell_Arcane_PortalStormWind",
  grind = "Interface\\Icons\\INV_Sword_04", BIND = "Interface\\Minimap\\Tracking\\Innkeeper",
  TRAIN = "Interface\\Minimap\\Tracking\\Class", town = "Interface\\Minimap\\Tracking\\Banker",
  MAIL = "Interface\\Minimap\\Tracking\\Mailbox", AH = "Interface\\MoneyFrame\\UI-GoldIcon", dungeon = "Interface\\Icons\\INV_Misc_Key_03",
  -- #116: the other town steps; a craft takes its profession's icon (UI.PROF_ICON) when the step names one
  BUY = "Interface\\Icons\\INV_Misc_Coin_01", COOK = "Interface\\Icons\\INV_Misc_Food_15",
  CRAFT = "Interface\\Icons\\Trade_BlackSmithing", GETFP = "Interface\\Minimap\\Tracking\\FlightMaster",
  BUFF = "Interface\\Icons\\Spell_Holy_WordFortitude", LOGOFF = "Interface\\Icons\\Spell_Nature_Sleep",
}
-- (now: the current loop's mark; places; dungeon lines deep blue, raids purple, the game's epic colour)
PP.COLOR = { quest = "ffd100", place = "9a9a9a", dungeon = "3d6dff", raid = "a335ee" }
-- #226: a profession's icon (UI.PROF_ICON), nil for none
function PP.ProfIcon(prof)
  local P = DR.UI and DR.UI.PROF_ICON
  return P and type(prof) == "string" and P[prof] and ("Interface\\Icons\\" .. P[prof]) or nil
end
-- #226: the profession a town step is for: its prof, or a TRAIN note's "Mining: ..." prefix
function PP.StepProf(st)
  if type(st) ~= "table" then return nil end
  local p = st.prof or st.profession
  if not p and st.type == "TRAIN" and type(st.note) == "string" then p = st.note:match("^%s*([%a ]-)%s*:") end
  return PP.ProfIcon(p) and p or nil
end
PP.TRAVEL = { hearth = "Hearthstone to", boat = "Boat to", zeppelin = "Zeppelin to", flight = "Fly to", portal = "Die and run back to",
  mount = "Ride to", walk = "Walk to", wyvern = "Fly to", bat = "Fly to" }

function PP.Paint(c, t) return "|cff" .. c .. tostring(t) .. "|r" end

-- #121: quest q's difficulty colour for your level (UI.DifficultyColor: the game's GetQuestDifficultyColor when it has
-- one, else the classic rule; the route's grey level wins), nil when its level is not known
function PP.QuestColor(q)
  local UI, N = DR.UI, DR.Nav
  if not (q and UI and UI.QuestLevel and UI.DifficultyColor) then return nil end
  local ql, gray = UI.QuestLevel(N, q)
  if not ql then return nil end
  local pl = N and N.MyLevel and tonumber(N.MyLevel()) or (UnitLevel and tonumber(UnitLevel("player"))) or ql
  return UI.DifficultyColor(ql, pl, gray, q)
end
-- a quest's name in its difficulty colour (as it is without a known level)
function PP.QuestPaint(q, name)
  local c = PP.QuestColor(q)
  return c and PP.Paint(c, name) or tostring(name)
end
-- #121: whether a DUNGEON step (or an Atlas dungeon stage's dg) is a raid: its own flag, else the dungeon list's (it
-- has no raids yet: purple waits for them)
function PP.IsRaid(st)
  if type(st) ~= "table" then return false end
  if st.raid then return true end
  local D = DR.Dungeon
  local key = st.key or st.name
  if not (D and D.Find and key) then return false end
  local ok, e = pcall(D.Find, key)
  return ok and type(e) == "table" and (e.raid or (tonumber(e.size) or 0) > 5) and true or false
end

-- A step's name with its chain part ("The Bloodsail Buccaneers 2/5"), as the window's rows say it.
function PP.StepName(st)
  local name = st.name or (st.q and titleOf(st.q)) or st.to or st.at or (DR.UI and DR.UI.TYPE_LABEL and DR.UI.TYPE_LABEL[st.type]) or st.type
  local N = DR.Nav
  if st.q and N and N.ChainPart then
    local ok, i, n = pcall(N.ChainPart, st.q)
    if ok and i and n and n > 1 then name = tostring(name) .. format(" %d/%d", i, n) end
  end
  return tostring(name or "")
end

-- "(52, 31)": a place's coordinates on its map; nil without them.
function PP.XY(t)
  if type(t) == "table" and tonumber(t.x) and tonumber(t.y) then
    return format("(%d, %d)", floor(t.x + 0.5), floor(t.y + 0.5))
  end
  return nil
end

-- A step's seconds on the page: its own work, plus its leg while that holds (V6.LegHolds; ctx: PP.LegCtx, what is
-- left to do and where you stand); a node step's minutes; nil for none.
function PP.StepSec(steps, j, ctx)
  local st = type(steps) == "table" and steps[j]
  if type(st) ~= "table" then return nil end
  if tonumber(st.sec) then
    local V6 = DR.Replan and DR.Replan.V6
    local leg = V6 and V6.LegHolds and V6.LegHolds(steps, j, ctx) or nil
    return max(0, tonumber(st.sec) - (tonumber(st.leg) or 0)) + (tonumber(leg) or 0)
  end
  if tonumber(st.minutes) then return tonumber(st.minutes) * 60 end
  return nil
end

-- the seconds of steps a..b (nil when none of them has a time)
local function stepsSec(steps, a, b, ctx)
  local sec, any = 0, false
  for j = a, b do
    local t = PP.StepSec(steps, j, ctx)
    if t then sec, any = sec + t, true end
  end
  return any and sec or nil
end

-- One group of a loop as a line (Loops.Build's group; steps: the line it was built from; ctx: PP.LegCtx's).
function PP.GroupLine(g, steps, ctx)
  local first = g.steps[1]
  local text, icon, tip
  if g.k == "hub" then
    local segs = {}
    for _, st in ipairs(g.steps) do
      if st.type == "ACCEPT" or st.type == "TURNIN" then
        local last = segs[#segs]
        local nm = PP.QuestPaint(st.q, PP.StepName(st))
        if last and last.k == st.type then last.n[#last.n + 1] = nm
        else segs[#segs + 1] = { k = st.type, n = { nm } } end
      end
    end
    local parts = {}
    for _, sg in ipairs(segs) do
      parts[#parts + 1] = (sg.k == "TURNIN" and "Turn in" or "Accept") .. " " .. table.concat(sg.n, ", ")
    end
    text = table.concat(parts, DOT)
    icon = segs[1] and PP.ICON[segs[1].k] or PP.ICON.ACCEPT
  elseif g.k == "field" or g.k == "grind" or g.k == "dungeon" then
    local parts = {}
    for _, st in ipairs(g.steps) do
      local verb, kind = "Do", nil
      if st.type == "GRIND" then verb, kind = "Grind", "grind"
      elseif st.type == "DUNGEON" then verb, kind = "Dungeon", "dungeon"
      elseif st.type == "COMPLETE" and DR.Actions and DR.Actions.FirstOpen then
        -- #121: the step's first open action (never "go": the page lists steps ahead; no write to the HUD's cache);
        -- a quest not in the log yet: its mobs say kill, else "Do"
        local ok, a = pcall(DR.Actions.FirstOpen, st)
        local v = ok and type(a) == "table" and DR.UI and DR.UI.ACTION_LABEL and DR.UI.ACTION_LABEL[a.kind]
        if v then verb, kind = v, a.kind
        elseif not (ok and a) and type(st.mobs) == "table" and #st.mobs > 0 and not (st.craft or st.explore) then
          verb, kind = (DR.UI and DR.UI.ACTION_LABEL and DR.UI.ACTION_LABEL.kill) or "Kill", "kill"
        end
      end
      if kind == "dungeon" then
        parts[#parts + 1] = PP.Paint(PP.IsRaid(st) and PP.COLOR.raid or PP.COLOR.dungeon, verb .. " " .. PP.StepName(st))
      elseif kind == "grind" then -- #116: a suggestion: where, the mobs' levels, until when
        local mob = type(st.mobs) == "table" and st.mobs[1] or nil
        parts[#parts + 1] = PP.GrindText(PP.StepName(st), st.map, PP.MobLevels(mob, st.ml), st.untilLevel)
      else
        parts[#parts + 1] = verb .. " " .. PP.QuestPaint(st.q, PP.StepName(st))
      end
      icon = icon or PP.ICON[kind or "kill"]
    end
    text = table.concat(parts, DOT)
  elseif g.k == "travel" then
    local mode = (first.type == "HEARTH" and "hearth") or (first.type == "BOAT" and "boat") or
      (first.type == "FLY" and first.mode == "boat" and (first.vessel == "zeppelin" and "zeppelin" or "boat")) or
      (first.type == "FLY" and (first.bird == "wyvern" and "wyvern" or first.bird == "bat" and "bat" or "flight")) or (first.type == "DEATHWARP" and "portal") or nil
    if not mode then
      local C = DR.Replan and DR.Replan.COST -- (COST.mount: the riding speed, once you have ridden)
      mode = (C and (tonumber(C.mount) or 0) > 0) and "mount" or "walk"
    end
    local dest = (first.type == "FLY" and type(first.dest) == "table" and first.dest.map) or first.map
    local where = (type(first.to) == "string" and first.to) or (dest and zone(dest)) or ""
    text = PP.TRAVEL[mode] .. " " .. tostring(where)
    icon = PP.ICON[mode]
  else -- town, note: #116 each visit with its reason (the step's why or note), all of them in the hover
    local TL = DR.UI and DR.UI.TYPE_LABEL or PP.NONE
    local parts, tips = {}, {}
    for _, st in ipairs(g.steps) do
      local n = st.name or st.at or st.note
      local piece = tostring(TL[st.type] or st.type) .. (n and (" " .. tostring(n)) or "")
      local why = st.why or st.note
      why = type(why) == "string" and why ~= n and why or nil
      parts[#parts + 1] = piece
      tips[#tips + 1] = piece .. (why and (": " .. why) or "")
    end
    text = #parts == 1 and tips[1] or table.concat(parts, DOT)
    tip = table.concat(tips, "\n")
    -- #226: the first step that names a profession picks its icon (a gather or trainer visit too)
    local pi
    for _, st in ipairs(g.steps) do pi = pi or PP.ProfIcon(PP.StepProf(st)) end
    icon = pi or PP.ICON[first.type] or PP.ICON.town
  end
  local xy = PP.XY(g.place)
  if xy then text = text .. "  " .. PP.Paint(PP.COLOR.place, xy) end
  return { text = text, icon = icon, right = PP.Fmt(stepsSec(steps, g.first, g.last, ctx)), indent = 2, tip = tip,
    font = g.state == "now" and "GameFontHighlight" or "GameFontHighlightSmall", group = g.k }
end

PP.LEAVE_GROUPS = 3 -- the leaving part: its first groups, then a count
PP.LEG_NEAR_YD = 100 -- (#121: the first step's leg holds while you stand this close to where it was measured from)
-- #121: what V6.LegHolds needs to judge a leg by what is left to do: the current index, left(k) (Nav:NextOpen's rule:
-- quest steps done, failed or skipped are passed over; worked out as far as asked, once per page build), where you
-- stand and the distance. PP.legAt: the first step left's leg start (PP.Sig redraws when you come or go from it).
function PP.LegCtx(N, steps, from)
  local left, reached = {}, from - 1
  local function isLeft(k)
    while reached < k do
      local _, j
      if N and N.NextOpen then _, j = N:NextOpen(reached) else j = reached + 1 end
      if not j or j <= reached then reached = #steps break end
      left[j], reached = true, j
    end
    return left[k] == true
  end
  local here
  local m, x, y
  if DR.Pos then m, x, y = DR.Pos() end
  if m and x and y then here = { map = m, x = x, y = y } end
  local ctx = { from = from, left = isLeft, here = here, dist = N and N.PointDistance, near = PP.LEG_NEAR_YD }
  -- (the first step left: its leg depends on where you stand)
  PP.legAt = nil
  local V6 = DR.Replan and DR.Replan.V6
  for k = from, #steps do
    if isLeft(k) then
      local st = steps[k]
      local at = type(st) == "table" and st.leg and V6 and V6.LegStart and V6.LegStart(st.legFrom)
      PP.legAt = at or nil
      break
    end
  end
  return ctx
end
-- whether you stand within LEG_NEAR_YD of `at` (no table made: PP.Sig asks it every 2 s)
do
  local pos = {}
  function PP.NearNow(at)
    local N = DR.Nav
    local m, x, y
    if DR.Pos then m, x, y = DR.Pos() end
    if not (at and m and x and y and N and N.PointDistance) then return false end
    pos.map, pos.x, pos.y = m, x, y
    local d = N.PointDistance(pos, at)
    return d ~= nil and d <= PP.LEG_NEAR_YD
  end
end
-- #121: whose work a step is, for Loops.Build's mine: a COMPLETE or TURNIN of a quest in stay s's lists (quests,
-- handins, accepts, completes) is its own, of another quest another stay's; an ACCEPT of its own quest is its own,
-- another's is neither (the plan takes pick-ups ahead on the way); other steps neither. nil when s lists no quest.
function PP.MineOf(s, p)
  if type(s) ~= "table" then return nil end
  -- (a GRIND or DUNGEON on another stay's map, p given, is another's work)
  local other = {}
  for _, o in ipairs(p and type(p.stays) == "table" and p.stays or {}) do
    if type(o) == "table" and o ~= s and o.map and o.map ~= s.map then other[o.map] = true end
  end
  local set, any = {}, false
  for _, f in ipairs({ "quests", "handins", "accepts", "completes" }) do
    for _, q in ipairs(type(s[f]) == "table" and s[f] or {}) do
      if tonumber(q) then set[tonumber(q)] = true; any = true end
    end
  end
  if not any then return nil end
  return function(st)
    local t, q = st.type, tonumber(st.q)
    if (t == "GRIND" or t == "DUNGEON") and other[st.map] then return false end
    if not q or not (t == "ACCEPT" or t == "COMPLETE" or t == "TURNIN") then return nil end
    if set[q] then return true end
    if t == "ACCEPT" then return nil end
    return false
  end
end
-- The current stay's loops as lines: a loop's head, then a line per group; {} without a live line or DR.Loops.
function PP.LoopLines(p, i)
  local N, Lo = DR.Nav, DR.Loops
  local steps = N and N.steps
  local s = p and p.stays and p.stays[i]
  if not (Lo and Lo.Build and type(steps) == "table" and #steps > 0 and type(s) == "table") then return {} end
  local nav = type(DingRushLog) == "table" and DingRushLog.nav or nil
  local from = type(nav) == "table" and tonumber(nav.step) or 1
  local ok, loops = pcall(Lo.Build, steps, { dist = N.PointDistance, from = from, current = from,
    stayMaps = s.map and { [s.map] = true } or nil, mine = PP.MineOf(s, p) })
  if not ok or type(loops) ~= "table" then return {} end
  local ctx = PP.LegCtx(N, steps, from)
  local out = {}
  local shownTo = from -- (#121: the last step a line shows: PP.Sig folds the line that far)
  for k, l in ipairs(loops) do
    local home = l.home or l.back or (l.groups[1] and l.groups[1].place)
    local where = home and home.map and (zone(home.map) .. (PP.XY(home) and (" " .. PP.XY(home)) or "")) or nil
    local head = (l.k == "leave" and "Leaving" or ("Loop " .. k)) .. (where and (DOT .. where) or "")
    out[#out + 1] = { text = head .. (l.state == "now" and "  " .. PP.Paint(PP.COLOR.quest, "now") or ""),
      right = l.k ~= "leave" and PP.Fmt(stepsSec(steps, l.first, l.last, ctx)) or nil, indent = 1, loop = k,
      font = l.state == "now" and "GameFontNormal" or "GameFontHighlight" }
    for n, g in ipairs(l.groups) do
      if l.k == "leave" and n > PP.LEAVE_GROUPS then -- (the rest of the line is the stays ahead: their own outlines)
        out[#out + 1] = { text = format("%d more steps after this stay", l.last - g.first + 1), indent = 2,
          font = "GameFontDisableSmall" }
        break
      end
      out[#out + 1] = PP.GroupLine(g, steps, ctx)
      if g.last > shownTo then shownTo = g.last end
    end
  end
  PP.sigTo = shownTo
  local own = 0 -- (#116: the loops of this stay, not the leaving part)
  for _, l in ipairs(loops) do if l.k ~= "leave" then own = own + 1 end end
  return out, own
end

-- #187: a dungeon stage as one line (PP.DungeonFacts' f): its name and first quests; the clear, the wait and every
-- quest in the hover
function PP.DungeonLine(f, lv, sec, raid)
  local names, tip = {}, { PP.DungeonPriceText(f) }
  local why = PP.DungeonWhyText(f, sec) -- (#214)
  if why then tip[#tip + 1] = why end
  for k, q in ipairs(f.quests) do
    if k <= 3 then names[#names + 1] = titleOf(q) end
    tip[#tip + 1] = titleOf(q)
  end
  local more = #f.quests > 3 and format(", %d more", #f.quests - 3) or ""
  -- #294: the entrance's source on the line itself (recorded, two sources, one source, the map pin)
  local src = f.es and PP.ES_SHORT[f.es] or (f.pin and "map pin") or nil
  local body = PP.Paint(raid and PP.COLOR.raid or PP.COLOR.dungeon, "Dungeon " .. f.name)
    .. (src and format(" [entrance: %s]", src) or "")
    .. (#names > 0 and (": " .. table.concat(names, ", ") .. more) or ": no quests")
  return { text = body .. (lv or ""), icon = PP.ICON.dungeon, right = sec and PP.Fmt(sec) or nil, indent = 2,
    tip = table.concat(tip, "\n"), font = "GameFontHighlightSmall" }
end

-- #214: stay i's dungeon stage in the plan record (plan.atlas.seq), or nil
function PP.DungeonStage(p, i)
  local A = type(p) == "table" and type(p.atlas) == "table" and p.atlas
  for _, a in ipairs(A and type(A.seq) == "table" and A.seq or {}) do
    if type(a) == "table" and a.k == "stage" and type(a.dg) == "table" and tonumber(a.st) == i then return a end
  end
end

-- A stay ahead's Atlas actions as lines (plan.atlas.seq: its stages and grinds, each with the stops before it), {}
-- without them.
function PP.OutlineLines(p, i)
  local A = type(p) == "table" and type(p.atlas) == "table" and p.atlas
  local seq = A and type(A.seq) == "table" and A.seq
  if not seq then return {} end
  local out, pend = {}, {}
  -- (#202: the plan's next stop, Moves.NextStop's, says what to gather before it: Gather.StopReady)
  local G = i == (tonumber(p.cur) or 0) + 1 and DR.Gather
  local ready = G and G.StopReady and G.StopReady() or nil
  -- (#202: the curve's ranks at a stop; #226: and the profession of each, for the stop's icon)
  local ranks, profOf = {}, {}
  if DR.Plan.GatherStopErrands then ranks, profOf = DR.Plan.GatherStopErrands(p) end
  if DR.Plan.CraftStopErrands then -- (#482: and the crafting goals' ranks)
    local cr, cp = DR.Plan.CraftStopErrands(p)
    for st, l in pairs(cr) do
      local all = ranks[st] or {}
      for _, x in ipairs(l) do all[#all + 1] = x end
      ranks[st], profOf[st] = all, profOf[st] or cp[st]
    end
  end
  for _, a in ipairs(seq) do
    if type(a) == "table" and a.k == "stop" then
      pend[#pend + 1] = a
    elseif type(a) == "table" and (a.k == "stage" or a.k == "grind") then
      if tonumber(a.st) == i then
        for _, st in ipairs(pend) do
          local todo = type(st.todo) == "table" and table.concat(st.todo, ", ") or ""
          if ranks[st] then todo = todo .. (todo ~= "" and ", " or "") .. table.concat(ranks[st], ", ") end
          out[#out + 1] = { text = "Stop at " .. mobName(st.town) .. (todo ~= "" and (": " .. todo) or ""),
            icon = PP.ProfIcon(profOf[st]) or PP.ICON.town, indent = 2, font = "GameFontHighlightSmall" }
          for _, o in ipairs(ready or {}) do
            out[#out + 1] = { text = o.line, icon = PP.ProfIcon(o.prof) or PP.ICON.TRAIN, indent = 3, font = "GameFontHighlightSmall" }
          end
          ready = nil
        end
        local s = type(p.stays) == "table" and p.stays[i]
        local f = a.k == "stage" and type(a.dg) == "table"
          and PP.DungeonFacts(a.dg.code, a.dg.key, type(s) == "table" and s.dq, a.dg)
        if f then
          local lv = (tonumber(a.at) and tonumber(a.to)) and format(" (level %s to %s)", DR.Lv(a.at), DR.Lv(a.to)) or ""
          out[#out + 1] = PP.DungeonLine(f, lv, a.sec, PP.IsRaid(a.dg))
          local why = PP.DungeonWhyText(f, a.sec) -- (#214: why the search took it)
          if why then out[#out + 1] = { text = why, indent = 3, font = "GameFontHighlightSmall" } end
        elseif a.k == "stage" then
          local names, qs = {}, type(a.q) == "table" and a.q or {}
          for k, q in ipairs(qs) do
            if k <= 4 then names[#names + 1] = a.dg and titleOf(q) or PP.QuestPaint(q, titleOf(q)) end
          end
          local more = #qs > 4 and format(", %d more", #qs - 4) or ""
          local lv = (tonumber(a.at) and tonumber(a.to)) and format(" (level %s to %s)", DR.Lv(a.at), DR.Lv(a.to)) or ""
          local body = (a.dg and "Dungeon" or "Quests") .. " " .. (#names > 0 and table.concat(names, ", ") .. more or zone(a.zone))
          if a.dg then body = PP.Paint(PP.IsRaid(a.dg) and PP.COLOR.raid or PP.COLOR.dungeon, body) end
          out[#out + 1] = { text = body .. lv,
            icon = a.dg and PP.ICON.dungeon or PP.ICON.ACCEPT, right = PP.Fmt(a.sec), indent = 2,
            font = "GameFontHighlightSmall" }
        else -- (#116: a suggestion: where, the mobs' levels, until when)
          out[#out + 1] = { text = PP.GrindText(a.mob and mobName(a.mob), a.zone, PP.MobLevels(a.mob, a.ml), a.to),
            icon = PP.ICON.grind, right = PP.Fmt(a.sec), indent = 2, font = "GameFontHighlightSmall" }
        end
      end
      pend = {}
    end
  end
  return out
end

-- #116: a stay with no actions to show (a done stay, no live line, a route's plan): its quests in one line (each in the
-- hover) and its grinds as suggestions, never the record's rows.
function PP.StayLines(p, i)
  local s = type(p) == "table" and type(p.stays) == "table" and p.stays[i]
  if type(s) ~= "table" then return {} end
  local out = {}
  local a = s.dungeon and PP.DungeonStage(p, i)
  local f = s.dungeon and PP.DungeonFacts(s.dungeon, nil, s.dq, a and a.dg)
  if f then -- (#187; #214: why the search took it)
    out[#out + 1] = PP.DungeonLine(f)
    local why = PP.DungeonWhyText(f, a and a.sec)
    if why then out[#out + 1] = { text = why, indent = 3, font = "GameFontHighlightSmall" } end
  end
  local qs = type(s.quests) == "table" and s.quests or {}
  if #qs > 0 then
    local names, plainNames = {}, {}
    for k, q in ipairs(qs) do
      names[k], plainNames[k] = PP.QuestPaint(q, titleOf(q)), titleOf(q)
    end
    out[#out + 1] = { text = format("This stay's %s: %s", #qs == 1 and "quest" or (#qs .. " quests"), table.concat(names, ", ")), icon = PP.ICON.ACCEPT,
      indent = 2, tip = table.concat(plainNames, "\n"), font = "GameFontHighlightSmall" }
  end
  for _, g in ipairs(PP.GrindLines(s)) do
    local xy = PP.XY(g.place)
    out[#out + 1] = { text = g.text .. (xy and ("  " .. PP.Paint(PP.COLOR.place, xy)) or ""), icon = PP.ICON.grind,
      indent = 2, font = "GameFontHighlightSmall" }
  end
  return out
end

