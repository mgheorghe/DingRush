-- ProfPage, part 1/2 (new #116, new #121): the Professions page's lines: each profession's skill, rank gate, what to do
-- now and why, the path, the mats by source and craft to sell. It reads the #109 core (Craft:Advise's memo) and
-- formats it; it never works a number out of its own.
local DR = DingRush
local PF = {}
DR.ProfPage = PF
local format, tostring, tonumber, type, ipairs, pairs, pcall = string.format, tostring, tonumber, type, ipairs, pairs, pcall
local tsort, concat = table.sort, table.concat
local DOT, TIMES = " \194\183 ", "\195\151"

-- the game's colours: quest yellow for work, green for done, enough or profit, red for a gate
PF.COLOR = { work = "ffd100", done = "20ff20", gate = "ff2020", short = "ff8040", grey = "9a9a9a", white = "ffffff",
  bank = "6fb6ff", mail = "c9a3ff", make = "e0b070", buy = "ffd100" }
PF.ICON = { ok = "Interface\\RaidFrame\\ReadyCheck-Ready", no = "Interface\\RaidFrame\\ReadyCheck-NotReady",
  alt = "Interface\\Minimap\\Tracking\\Mailbox", sell = "Interface\\MoneyFrame\\UI-GoldIcon",
  none = "Interface\\Icons\\INV_Misc_QuestionMark" }
PF.RANK = { [75] = "Apprentice", [150] = "Journeyman", [225] = "Expert", [300] = "Artisan" } -- by the cap
-- a step's colour by MatsFor's kind (its own words say the source); an alt's stock always reads "mail it"
PF.SRC = { bank = "bank", mail = "mail", alt = "mail", split = "make", combine = "make", make = "make", smelt = "make",
  vendor = "buy", ah = "buy" }
PF.SEG_MAX = 6 -- path lines a card shows
PF.STEP_MAX = 8 -- step lines a card shows

local function paint(c, t) return "|cff" .. c .. tostring(t) .. "|r" end
PF.Paint = paint
local OK = "|T" .. PF.ICON.ok .. ":12|t"
local function money(c) local C = DR.Craft return C and C.Money and C.Money(c) or tostring(c) end
local function itemName(id) local C = DR.Craft return C and C.ItemName and C.ItemName(id) or ("item " .. tostring(id)) end
local function add(out, l) out[#out + 1] = l; return l end

-- the rank line: "Expert ok · next rank: Artisan at 200, level 35 ok", a level gate in red, a book or quest rank
function PF.GateText(p, adv, myLevel)
  local C = DR.Craft
  local cur = PF.RANK[p.max]
  local head = cur and (cur .. " " .. OK) or nil
  local nxt
  local okG, g = pcall(C.RankGate, p, myLevel)
  if okG and type(g) == "table" then
    if g.gated then nxt = paint(PF.COLOR.gate, C.GateText(g))
    else -- (the tick only when your level is known: without it RankGate says not gated)
      nxt = format("next rank: %s at %d%s", g.rank, g.skill or 0,
        g.level and format(", level %d%s", g.level, g.me and (" " .. OK) or "") or "")
    end
  elseif type(adv) == "table" and type(adv.bookNote) == "string" then
    nxt = "next rank: " .. adv.bookNote
  elseif C.RankSource then
    local okR, rs = pcall(C.RankSource, p.name, p.max)
    if okR and type(rs) == "table" then nxt = format("next rank: %s is a %s at %d", rs.rank, rs.kind or "book", rs.skill or 0) end
  end
  if not nxt and p.rank >= p.max then nxt = paint(PF.COLOR.done, "the last rank here") end
  if head and nxt then return head .. DOT .. nxt end
  return head or nxt
end

-- this profession's advice job is queued or running (Craft.JOBS keys "advise <name>|<ahead>")
function PF.JobFor(name)
  local C = DR.Craft
  local J = C and C.JOBS
  if C and type(C.jobBuild) == "table" and C.jobBuild[name] then return true end
  local pre = "advise " .. tostring(name) .. "|"
  for k in pairs(J and type(J.byKey) == "table" and J.byKey or {}) do
    if type(k) == "string" and k:sub(1, #pre) == pre then return true end
  end
  return false
end

-- what to do now: text, colour; the why under it is adv.why. No advice: its own job is making it, else the tile's
-- text (a gatherer whose next rank is trainable: the core leaves that row to the trainer text on purpose)
local function nowText(p, adv, side, ahead, myLevel)
  if type(adv) ~= "table" then
    if PF.JobFor(p.name) then return "Working out its plan", PF.COLOR.grey end
    local UI = DR.UI
    local okN, note = pcall(UI and UI.ProfNote, p, side, ahead, myLevel)
    if okN and type(note) == "string" and note ~= "" then return (note:gsub("^%l", string.upper)), PF.COLOR.work end
    if p.rank >= p.max then return "At its cap", PF.COLOR.done end
    return "Nothing to do for now", PF.COLOR.white
  end
  if adv.kind == "idle" then
    if p.rank >= p.max then return "At its cap", PF.COLOR.done end
    return "Quiet here", PF.COLOR.white
  end
  if adv.kind == "gate" then return adv.text, PF.COLOR.gate end
  if adv.kind == "noscan" then return adv.text, PF.COLOR.white end
  return adv.text or "Nothing to do for now", PF.COLOR.work
end

-- the path: one line a segment, "now" on the one your skill is in
function PF.PathLines(out, p, adv)
  local C = DR.Craft
  local segs = type(adv.segments) == "table" and adv.segments or nil
  if not (segs and #segs > 0 and C.SegText) then return end
  add(out, { text = "The path", font = "GameFontNormalSmall", kind = "sec", indent = 1 })
  for k, st in ipairs(segs) do
    if k > PF.SEG_MAX then
      add(out, { text = format("... %d more", #segs - PF.SEG_MAX), font = "GameFontDisableSmall", kind = "path", indent = 2 })
      break
    end
    local okT, t = pcall(C.SegText, st, p.name, p.rank)
    if okT and t then
      local now = (tonumber(st.from) or 0) <= p.rank and p.rank < (tonumber(st.to) or 0)
      add(out, { text = format("%d. %s", k, t), right = now and "now" or "later", font = "GameFontHighlightSmall",
        kind = "path", indent = 2 })
    end
  end
  if type(adv.reason) == "string" and adv.reason ~= "" then
    add(out, { text = adv.reason, font = "GameFontDisableSmall", kind = "why", indent = 3 })
  end
end

-- the mats: each reagent as MatsFor counted it (need, the bags, whether own stock covers it), then every step after
-- the bags in its source's colour, then what no source covers
function PF.MatLines(out, adv)
  local C = DR.Craft
  local items = type(adv.items) == "table" and adv.items or nil
  local steps = type(adv.steps) == "table" and adv.steps or {}
  if not items and #steps == 0 then return end
  add(out, { text = format("Mats for %s %s%d", tostring(adv.what or "the craft"), TIMES, tonumber(adv.count) or 1),
    font = "GameFontNormalSmall", kind = "sec", indent = 1 })
  if items then
    local ids = {}
    for item in pairs(items) do ids[#ids + 1] = item end
    tsort(ids, function(a, b) return tostring(itemName(a)) < tostring(itemName(b)) end)
    for _, item in ipairs(ids) do
      local d = items[item]
      local col = d.ownAll and PF.COLOR.done or ((tonumber(d.short) or 0) > 0 and PF.COLOR.short) or PF.COLOR.white
      add(out, { text = format("%s %s%d", itemName(item), TIMES, tonumber(d.need) or 0), font = "GameFontHighlightSmall",
        kind = "mat", right = paint(col, format("bags %d", tonumber(d.bags) or 0)), indent = 2, item = item })
    end
  end
  local shown = 0
  for _, s in ipairs(steps) do
    local src = PF.SRC[s.kind]
    local t = src and C.StepText(s)
    if t then
      shown = shown + 1
      if shown > PF.STEP_MAX then break end
      if s.kind == "alt" then t = "mail it: " .. t:gsub("^mail ", "") end -- (never "have": the alt still has it)
      add(out, { text = paint(PF.COLOR[src], t), font = "GameFontHighlightSmall", kind = "step", src = s.kind, indent = 2 })
    end
  end
  local short = (type(adv.go) == "table" and adv.go.short) or adv.short
  for _, s in ipairs(type(short) == "table" and short or {}) do
    add(out, { text = paint(PF.COLOR.short, format("short %d %s: no source here", tonumber(s.n) or 0, itemName(s.item))),
      font = "GameFontHighlightSmall", kind = "short", indent = 2 })
  end
  local e = adv.cost
  if type(e) == "table" and tonumber(e.cost) then
    local back = (tonumber(e.value) or 0) > 0 and format(", about %s back", money(e.value)) or ""
    local have = GetMoney and tonumber(GetMoney())
    add(out, { text = format("Mats about %s%s.%s", money(e.cost), back, have and format(" You have about %s.", money(have)) or ""),
      font = "GameFontDisableSmall", kind = "money", indent = 2 })
  end
end

-- craft to sell: every recipe at your skill that pays (adv.sell), else a craft row (or its own-stock trip) says none does
local CRAFT_ROW = { craft = true, mats = true }
function PF.SellLines(out, adv)
  local C = DR.Craft
  local sell = type(adv.sell) == "table" and adv.sell or nil
  if not sell and not CRAFT_ROW[adv.kind] then return end
  add(out, { text = "Craft to sell", font = "GameFontNormalSmall", kind = "sec", indent = 1 })
  if not sell then
    add(out, { text = "Nothing you can make pays at your skill.", font = "GameFontDisableSmall", kind = "sell", indent = 2 })
    return
  end
  for _, sl in ipairs(sell) do
    local okS, t = pcall(C.SellText, sl)
    if okS and t then
      add(out, { text = paint(PF.COLOR.done, t), icon = PF.ICON.sell, font = "GameFontHighlightSmall", kind = "sell", indent = 2 })
    end
  end
end

-- one profession's card: the head (icon, name, skill), its bar, the rank gate, now and why, the path, the mats, sell
function PF.CardLines(out, p, adv, myLevel, side, ahead)
  add(out, { text = tostring(p.name), icon = p.icon or PF.ICON.none, right = format("%d / %d", p.rank, p.max),
    font = "GameFontNormal", kind = "head", prof = p.name })
  add(out, { bar = { value = p.rank, max = p.max, cap = p.rank >= p.max }, kind = "bar", text = "" })
  local C = DR.Craft
  if C.Quiet and C.Quiet(p.name) then
    add(out, { text = "Set to never in the settings: no plan, no mats kept.", font = "GameFontDisableSmall", kind = "quiet", indent = 1 })
    return
  end
  local gt = PF.GateText(p, adv, myLevel)
  if gt then add(out, { text = gt, font = "GameFontHighlightSmall", kind = "gate", indent = 1 }) end
  local t, col = nowText(p, adv, side, ahead, myLevel)
  add(out, { text = paint(col, t), font = "GameFontHighlight", kind = "now", indent = 1 })
  if type(adv) ~= "table" then return end
  if type(adv.why) == "string" and adv.why ~= "" then
    add(out, { text = adv.why, font = "GameFontDisableSmall", kind = "why", indent = 2 })
  end
  if type(adv.stepText) == "string" and adv.stepText ~= "" then
    add(out, { text = adv.stepText, font = "GameFontHighlightSmall", kind = "then", indent = 2 })
  end
  PF.PathLines(out, p, adv)
  PF.MatLines(out, adv)
  PF.SellLines(out, adv)
end

-- the account's other characters here and their professions (their plans need them logged in)
function PF.AltLines(out)
  local A = DR.Account
  local okH, list = pcall(function() return A and A.Helpers and A.Helpers() end)
  if not (okH and type(list) == "table") then return end
  local any
  for _, h in ipairs(list) do
    if type(h.recipes) == "table" and #h.recipes > 0 then
      if not any then
        any = true
        add(out, { text = " ", kind = "gap" })
        add(out, { text = "Your other characters", font = "GameFontNormal", kind = "althead" })
        add(out, { text = "Their own plans show when you play them; what they hold shows above as \"mail it\".",
          font = "GameFontDisableSmall", kind = "altnote", indent = 1 })
      end
      local parts = {}
      for _, r in ipairs(h.recipes) do parts[#parts + 1] = format("%s %s", tostring(r.prof), r.skill and tostring(r.skill) or "?") end
      add(out, { text = format("%s%s: %s", tostring(h.name), h.level and format(", level %d", h.level) or "", concat(parts, DOT)),
        icon = PF.ICON.alt, font = "GameFontHighlightSmall", kind = "alt", indent = 1 })
    end
  end
end

-- the page: the title, this character, a card a profession, the alts. Records what it read for PF.Changed.
function PF.PageLines()
  local out = {}
  local C, UI, N = DR.Craft, DR.UI, DR.Nav
  add(out, { text = "Professions  -  DingRush v" .. tostring(DR.version), font = "GameFontNormalLarge", kind = "title" })
  add(out, { text = "What each profession does next, where its mats come from, and why.", font = "GameFontHighlight", kind = "intro" })
  local myLevel = N and N.MyLevel and N.MyLevel() or (UnitLevel and tonumber(UnitLevel("player")))
  local have = GetMoney and tonumber(GetMoney())
  add(out, { text = format("This character%s%s", myLevel and format(", level %d", myLevel) or "",
    have and (", about " .. money(have)) or ""), font = "GameFontDisableSmall", kind = "char" })
  local seen = PF.Remember()
  local okP, profs = pcall(UI and UI.ReadProfessions)
  if not (okP and type(profs) == "table") or #profs == 0 then
    add(out, { text = "No professions yet.", font = "GameFontDisable", kind = "none" })
  else
    local side = N and N.route and N.route.side
    for _, p in ipairs(profs) do
      add(out, { text = " ", kind = "gap" })
      local adv
      local ahead = UI.ProfAhead and UI.ProfAhead(N, p)
      if C and C.Advise and not (C.Quiet and C.Quiet(p.name)) then
        -- the memo, or (in the game) the last advice while its job makes the new one: no Compute on this stack
        local okA, a = pcall(C.Advise, C, p, side, ahead, myLevel, true)
        adv = okA and type(a) == "table" and a or nil
      end
      seen.n = seen.n + 1
      seen.names[seen.n] = p.name
      PF.CardLines(out, p, adv, myLevel, side, ahead)
    end
  end
  PF.AltLines(out)
  PF.Remember(seen, true)
  return out
end
