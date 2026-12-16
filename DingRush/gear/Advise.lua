-- Gear advise (#384): the upgrade, the per-spec tooltip and the reward pick, from one model call on DR.GearModel
-- (#383). Without that model the answer is a stub and live/Gear.lua's WEIGHTS tables remain the fallback.
local _, DR = ...

local Advise = {}
DR.GearAdvise = Advise

local format, abs, floor = string.format, math.abs, math.floor
local ICON = { tank = "shield", dps = "sword", healer = "cross", heal = "cross" }
local STAT = {
  ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
  ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_ATTACK_POWER_SHORT = "ap",
  ITEM_MOD_SPELL_POWER_SHORT = "sp", ITEM_MOD_SPELL_HEALING_DONE_SHORT = "healing",
  ITEM_MOD_SPELL_HEALING_DONE = "healing", ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "defense",
  RESISTANCE1_NAME = "holy_res", RESISTANCE2_NAME = "fire_res", RESISTANCE3_NAME = "nature_res",
  RESISTANCE4_NAME = "frost_res", RESISTANCE5_NAME = "shadow_res", RESISTANCE6_NAME = "arcane_res",
}
-- A random suffix's tooltip line ("+14 Attack Power") by its words (#684, #688)
local LINE_STAT = { Strength = "str", Agility = "agi", Stamina = "sta", Intellect = "int", Spirit = "spi",
  ["Attack Power"] = "ap", ["Healing Spells"] = "healing", ["Spell Power"] = "sp", ["Spell Damage"] = "sp",
  ["Damage and Healing Spells"] = "sp", Defense = "defense", ["Holy Resistance"] = "holy_res",
  ["Fire Resistance"] = "fire_res", ["Nature Resistance"] = "nature_res", ["Frost Resistance"] = "frost_res",
  ["Shadow Resistance"] = "shadow_res", ["Arcane Resistance"] = "arcane_res",
}
local ALL_RES = { "fire_res", "nature_res", "frost_res", "shadow_res", "arcane_res" }
local SLOT = {
  INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CHEST = "chest",
  INVTYPE_ROBE = "chest", INVTYPE_WAIST = "waist", INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet",
  INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_FINGER = "finger", INVTYPE_TRINKET = "trinket",
  INVTYPE_CLOAK = "cloak", INVTYPE_WEAPON = "mainhand", INVTYPE_WEAPONMAINHAND = "mainhand",
  INVTYPE_2HWEAPON = "mainhand", INVTYPE_WEAPONOFFHAND = "offhand", INVTYPE_SHIELD = "offhand",
  INVTYPE_HOLDABLE = "offhand", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged",
  INVTYPE_THROWN = "ranged", INVTYPE_RELIC = "ranged",
}

-- The margin is 0.3% of the goal (GearMath.K.TIE_MARGIN). Inside it, a piece is a tie, never an upgrade.
function Advise.Margin()
  local k = DR.GearMath and DR.GearMath.K
  local m = k and tonumber(k.TIE_MARGIN)
  return (m and m > 0) and m or 0.003
end

-- The evaluator from G08. A table with stub = true, or no compare entry, is not it.
function Advise.Model()
  local M = DR.GearModel
  if type(M) ~= "table" or M.stub then return nil end
  if M.Compare or M.Loadout or M.Dungeon then return M end
  return nil
end

function Advise.Spec(spec)
  if type(spec) ~= "table" then
    return { name = tostring(spec or "your spec"), role = "dps", icon = "sword" }
  end
  local role = spec.role or "dps"
  return { name = spec.name or spec.key or "your spec", role = role, icon = spec.icon or ICON[role] or "check",
    key = spec.key }
end

local function pct(x)
  if type(x) ~= "number" then return "n/a" end
  local p = x * 100
  if abs(p) < 0.05 then return "+0.0%" end
  local sign = p > 0 and "+" or ""
  return format("%s%.1f%%", sign, p)
end

function Advise.PartsText(parts)
  if type(parts) ~= "table" then return "no split from the model" end
  return format("stats %s, damage and speed %s, proc %s", pct(tonumber(parts.stats) or 0),
    pct(tonumber(parts.weapon) or 0), pct(tonumber(parts.proc) or 0))
end

local function partsZero(parts)
  if type(parts) ~= "table" then return true end
  for _, k in ipairs({ "stats", "weapon", "proc" }) do
    if abs(tonumber(parts[k]) or 0) >= 1e-9 then return false end
  end
  return true
end

local function stubRow(spec, rule)
  return { upgrade = false, tie = false, same = false, stub = true, spec = Advise.Spec(spec),
    margin = Advise.Margin(), rule = rule }
end

function Advise.RowRule(row)
  local name = row.spec and row.spec.name or "this spec"
  if row.same then return format("same as what %s wears", name) end
  if row.mixLabel then name = format("%s (%s)", name, row.mixLabel) end -- #824: what it was scored for
  if row.tie then return format("a tie for %s, under %.1f%%, not an upgrade", name, (row.margin or 0.003) * 100) end
  if row.upgrade and row.empty then return format("upgrade for %s, %s, fills an empty slot", name, pct(row.delta)) end
  if row.upgrade then return format("upgrade for %s, %s", name, pct(row.delta)) end
  return format("not an upgrade for %s, %s", name, pct(row.delta))
end

-- One spec. worn nil is an empty slot. opts.loadout is {main, off}: a two-hander against one-hand plus off-hand.
function Advise.One(spec, item, worn, opts)
  local M = Advise.Model()
  if not M then return stubRow(spec, "the gear model is not loaded (#383)") end
  opts = opts or {}
  local ok, got
  if opts.loadout then
    if not M.Loadout then return stubRow(spec, "a one-hand and off-hand against a two-hander needs the model (#383)") end
    ok, got = pcall(M.Loadout, M, spec, item, opts.loadout, opts.mix)
  elseif M.Compare then
    ok, got = pcall(M.Compare, M, spec, item, worn, opts.mix)
  else
    return stubRow(spec, "the gear model is not loaded (#383)")
  end
  if not (ok and type(got) == "table") then return stubRow(spec, "the gear model did not answer (#383)") end
  local margin = tonumber(got.margin) or Advise.Margin()
  local delta = tonumber(got.delta_pct or got.delta)
  local parts = type(got.parts) == "table" and got.parts or nil
  local tie, upgrade, same = false, false, false
  if delta ~= nil then
    tie = abs(delta) < margin
    upgrade = (not tie) and delta > 0
    same = abs(delta) < 1e-9 and partsZero(parts)
  end
  if same then tie, upgrade = true, false end
  local row = { upgrade = upgrade, tie = tie, same = same, delta = delta, parts = parts, stub = false,
    spec = Advise.Spec(spec), margin = margin, empty = worn == nil and not opts.loadout,
    mix = type(got.mix) == "table" and got.mix or nil, mixLabel = type(got.label) == "string" and got.label or nil }
  row.rule = Advise.RowRule(row)
  return row
end

local function kept(opts)
  if opts and type(opts.specs) == "table" and #opts.specs > 0 then return opts.specs end
  local M = Advise.Model()
  if M and M.Kept then
    local ok, list = pcall(M.Kept, M)
    if ok and type(list) == "table" and #list > 0 then return list end
  end
  return { { name = "your spec", role = "dps", icon = "sword" } }
end

-- Every kept spec. upgrade is true only when a spec gains by at least the margin. A tie is never an upgrade.
function Advise.Decide(item, worn, opts)
  opts = opts or {}
  local specs = kept(opts)
  local rows, anyUp, anyTie, anyLoss, best, stub = {}, false, false, false, nil, false
  for i, spec in ipairs(specs) do
    local row = Advise.One(spec, item, worn, opts)
    rows[i] = row
    if row.stub then stub = true end
    if row.upgrade then
      anyUp = true
      if not best or (row.delta or 0) > (best.delta or 0) then best = row end
    elseif row.tie then
      anyTie = true
    else
      anyLoss = true
    end
  end
  local allSame = #rows > 0
  for _, row in ipairs(rows) do if not row.same then allSame = false end end
  local rule
  if stub and not anyUp then
    rule = rows[1] and rows[1].rule or "the gear model is not loaded (#383)"
  elseif anyUp then
    rule = best.rule
  elseif anyTie and not anyLoss then
    rule = "a tie: under the margin, not an upgrade"
  else
    rule = "not an upgrade"
  end
  return { upgrade = anyUp, tie = anyTie and not anyUp, same = allSame, stub = stub or nil, rows = rows,
    rule = rule, delta = best and best.delta or (rows[1] and rows[1].delta), margin = Advise.Margin() }
end

-- #375 picks one line, bars or sentences. Bars until that choice (the recommendation for the game tooltip).
function Advise.Style()
  local g = DR.GearSettings
  local s = g and g.Get and g.Get("tip")
  if s == "line" or s == "bars" or s == "sentences" then return s end
  return "bars"
end

function Advise.Bar(delta)
  local n, mag = 10, abs(delta or 0) / 0.03
  if mag > 1 then mag = 1 end
  local filled = floor(mag * n + 0.5)
  if filled < 0 then filled = 0 elseif filled > n then filled = n end
  local mark = (delta or 0) < 0 and "-" or "+"
  return "[" .. string.rep(mark, filled) .. string.rep(".", n - filled) .. "]"
end

local function specLine(row, style)
  local spec = row.spec or {}
  local icon, name = spec.icon or "check", spec.name or "this spec"
  local gain, parts = pct(row.delta), Advise.PartsText(row.parts)
  local word = row.tie and "a tie" or (row.upgrade and "an upgrade" or "not an upgrade")
  if style == "line" then return format("%s  %s  %s  %s", icon, name, gain, word) end
  if style == "sentences" then
    return format("For %s (%s), %s is %s. %s", name, icon, gain, word, parts)
  end
  return format("%s  %s  %s  %s  %s", icon, name, Advise.Bar(row.delta), gain, parts)
end

-- #824: a blend whose shares disagree: each share's verdict, for a dimmer line ("questing +1.3%, dungeon tank -2.3%")
function Advise.MixNote(row)
  local mix = type(row) == "table" and row.mix
  if type(mix) ~= "table" or #mix < 2 then return nil end
  local up, down, parts = false, false, {}
  for i, m in ipairs(mix) do
    local d = tonumber(m.delta_pct) or 0
    up, down = up or d > 0, down or d < 0
    parts[i] = m.priority == "questing" and format("questing %s", pct(d)) or format("%s %s %s", m.priority, m.purpose, pct(d))
  end
  if not (up and down) then return nil end
  return table.concat(parts, ", ")
end

-- GearQuest's rank, only while that addon is loaded: a second opinion, never the verdict (#384).
function Advise.QuestLine(ranks)
  if not _G.GearQuest or type(ranks) ~= "table" then return nil end
  if ranks.rank then return format("GearQuest: Rank #%d for your level", ranks.rank) end
  if ranks.bis then return format("GearQuest: #%d on your BiS list", ranks.bis) end
  if ranks.unranked then return "GearQuest: not ranked for your spec" end
  return nil
end

function Advise.View(verdict, style, ranks)
  verdict = type(verdict) == "table" and verdict or {}
  style = style or Advise.Style()
  local lines = {}
  local notes = {}
  for _, row in ipairs(verdict.rows or {}) do
    lines[#lines + 1] = specLine(row, style)
    notes[#notes + 1] = Advise.MixNote(row)
  end
  local rule = verdict.rule or "not an upgrade"
  return { style = style, lines = lines, notes = notes, rule = rule, tip = "DingRush: " .. rule, quest = Advise.QuestLine(ranks),
    upgrade = verdict.upgrade and true or false, tie = verdict.tie and true or false }
end

function Advise.Paint(tt, verdict, ranks)
  if not (tt and tt.AddLine and DR.Tip and DR.Tip.Line) then return nil end
  local view = Advise.View(verdict, nil, ranks)
  for _, text in ipairs(view.lines) do DR.Tip.Line(tt, text) end
  DR.Tip.Line(tt, view.tip, { 0.45, 0.75, 1 })
  for _, text in ipairs(view.notes) do DR.Tip.Line(tt, text, { 0.6, 0.6, 0.6 }) end
  if view.quest then DR.Tip.Line(tt, view.quest, { 0.7, 0.7, 0.7 }) end
  return view
end

-- The dungeon card: NEED only when the same verdict calls it an upgrade, otherwise GREED.
function Advise.Roll(verdict)
  if type(verdict) == "table" and verdict.upgrade then return "NEED", verdict.rule end
  local rule = type(verdict) == "table" and verdict.rule or "not an upgrade"
  return "GREED", rule
end

---------------------------------------------------------------------------
-- An item as the model reads it: stats, weapon (damage and speed), proc. From the link and the tooltip.
---------------------------------------------------------------------------
local function strip(t)
  return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

local function side(l)
  if type(l) ~= "table" then return "", "" end
  return strip(l.left or l.leftText), strip(l.right or l.rightText)
end

local function noteProc(item, text)
  local proc = item.proc or { src = "tooltip", text = text }
  local mn, mx = text:match("(%d+)%s+to%s+(%d+)")
  if mn then proc.min, proc.max = tonumber(mn), tonumber(mx) end
  local school = text:match("(%a+) damage")
  if school then proc.school = school:lower() end
  local low = text:lower()
  if low:find("every time you block", 1, true) then proc.on = "block" -- #775
  elseif low:find("when struck", 1, true) then proc.on, proc.chance = "struck", tonumber(low:match("(%d+%.?%d*)%%%s+chance")) end
  if low:find("mechanical", 1, true) and (text:find("2x", 1, true) or low:find("twice", 1, true) or low:find("2 times", 1, true)) then
    proc.vs = proc.vs or {}
    proc.vs.mechanical = 2
  end
  item.proc = proc
end

function Advise.Read(lines, stats, equipLoc, name)
  local item = { name = name, slot = SLOT[equipLoc] or "gear", equipLoc = equipLoc, stats = {} }
  if equipLoc == "INVTYPE_2HWEAPON" then item.hands = "2h" end
  if equipLoc == "INVTYPE_SHIELD" then item.shield = true end
  local speed, dps, dmin, dmax
  for _, l in ipairs(lines or {}) do
    local t, r = side(l)
    speed = speed or tonumber(r:match("Speed%s+(%d+%.?%d*)") or t:match("Speed%s+(%d+%.?%d*)"))
    dps = dps or tonumber(t:match("%((%d+%.?%d*)%s+damage per second%)"))
    if not dmin then dmin, dmax = t:match("(%d+)%s*%-%s*(%d+)%s+Damage") end
    if t:find("Chance on hit:") or t:find("^%s*Equip:") then noteProc(item, t) end
  end
  local seen = {}
  for k, v in pairs(type(stats) == "table" and stats or {}) do
    if type(v) == "number" then
      if STAT[k] then seen[STAT[k]] = true end
      if k == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then dps = dps or v
      elseif k == "RESISTANCE0_NAME" then item.armor = v
      elseif STAT[k] then item.stats[STAT[k]] = v end
    end
  end
  for _, l in ipairs(lines or {}) do -- #684: "+8 Strength" from the tooltip, which shows the random suffix
    local n, words = side(l):match("^%s*%+(%d+)%s+([%a ]-)%s*$")
    for i = 1, words == "All Resistances" and #ALL_RES or 1 do
      local k = words == "All Resistances" and ALL_RES[i] or LINE_STAT[words or ""]
      if k and not seen[k] then item.stats[k] = (item.stats[k] or 0) + tonumber(n) end
    end
  end
  if speed then
    if not dps and dmin and dmax then dps = (tonumber(dmin) + tonumber(dmax)) / 2 / speed end
    item.weapon = { speed = speed, dps = dps, min = tonumber(dmin), max = tonumber(dmax) }
  end
  item.effects = DR.GearMath and DR.GearMath.Effects and DR.GearMath.Effects.Read(lines) -- #693
  return item
end

local function instant(id)
  local f = DR.Live and DR.Live._ and DR.Live._.itemInstant
  if not f then return nil end
  local ok, classID, sub, equipLoc = pcall(f, id)
  if not ok then return nil end
  return classID, sub, equipLoc
end

function Advise.LinkStats(link)
  local f = (C_Item and C_Item.GetItemStats) or _G.GetItemStats
  if not (f and link) then return nil end
  local ok, stats = pcall(f, link)
  if ok and type(stats) == "table" then return stats end
  return nil
end

function Advise.Piece(link, lines, equipLoc, name)
  local item = Advise.Read(lines, Advise.LinkStats(link), equipLoc, name)
  item.link = link
  if type(link) == "string" then item.id = tonumber(link:match("item:(%d+)")) end
  return item
end

function Advise.ChoiceLines(link)
  local T = _G.C_TooltipInfo
  if not (T and T.GetHyperlink and link) then return nil end
  local ok, data = pcall(T.GetHyperlink, link)
  if not (ok and type(data) == "table" and type(data.lines) == "table") then return nil end
  local lines = {}
  for _, l in ipairs(data.lines) do
    if type(l) == "table" then
      lines[#lines + 1] = { left = l.leftText or l.left or "", right = l.rightText or l.right or "" }
    end
  end
  return lines
end

-- True when the piece has something the model can score (stats, a weapon, armor, a shield or a proc).
local function modelable(item)
  if type(item) ~= "table" then return false end
  if item.weapon or item.shield or (tonumber(item.armor) or 0) > 0 or item.proc then return true end
  for _, v in pairs(item.stats or {}) do
    if type(v) == "number" and v ~= 0 then return true end
  end
  return false
end

-- The worn piece in an inventory slot, or nil when that slot is empty.
function Advise.Hand(live, slot)
  if not (live and live.EquippedEval) then return nil end
  local spec = live.GearSpec and live:GearSpec() or nil
  local ev = live:EquippedEval(slot, spec)
  if not (ev and ev.link) then return nil end
  local _, _, equipLoc = instant(ev.link)
  local name = ev.link:match("%[(.-)%]")
  local item = Advise.Piece(ev.link, ev.lines, equipLoc, name)
  item.inv = slot
  return item
end

-- A slot that has a link the model could not read: stand-in weights must answer instead.
local function unread(live, slot)
  if not (live and live.EquippedEval) then return false end
  local spec = live.GearSpec and live:GearSpec() or nil
  local ev = live:EquippedEval(slot, spec)
  if not (ev and ev.link) then return false end
  local hand = Advise.Hand(live, slot)
  return not modelable(hand)
end

function Advise.WantsLoadout(equipLoc, live)
  if equipLoc == "INVTYPE_2HWEAPON" then
    return Advise.Hand(live, 16) ~= nil or Advise.Hand(live, 17) ~= nil
  end
  if equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND"
    or equipLoc == "INVTYPE_WEAPONOFFHAND" or equipLoc == "INVTYPE_SHIELD" then
    local main = Advise.Hand(live, 16)
    return main and main.hands == "2h" or false
  end
  return false
end

function Advise.Targets(live, equipLoc, slots)
  if equipLoc ~= "INVTYPE_WEAPON" then return slots end
  local off = Advise.Hand(live, 17)
  local loc = off and off.equipLoc
  if loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND" then return { 16, 17 } end
  return { 16 }
end

function Advise.Against(item, list, opts)
  local emptyUp, wornUp, fallback
  for _, row in ipairs(list or {}) do
    local v = Advise.Decide(item, row.item, opts)
    v.into = row.slot
    if not row.item then
      if v.upgrade then emptyUp = emptyUp or v end
      fallback = fallback or v
    elseif v.upgrade and (not wornUp or (v.delta or 0) > (wornUp.delta or -1e9)) then
      wornUp = v
    else
      fallback = fallback or v
    end
  end
  return emptyUp or wornUp or fallback
end

-- The one call the bag scan, the tooltip and the reward pick share.
-- nil: a worn slot is equipped but the model cannot read it, so live/Gear.lua keeps the stand-in weights.
function Advise.Judge(live, item, equipLoc, slots)
  if Advise.WantsLoadout(equipLoc, live) then
    if unread(live, 16) or unread(live, 17) then return nil end
    local v = Advise.Decide(item, nil, { loadout = { main = Advise.Hand(live, 16), off = Advise.Hand(live, 17) } })
    v.into = 16
    return v
  end
  local list = {}
  for _, sl in ipairs(Advise.Targets(live, equipLoc, slots) or {}) do
    if unread(live, sl) then return nil end
    list[#list + 1] = { slot = sl, item = Advise.Hand(live, sl) }
  end
  if #list == 0 then return Advise.Decide(item, nil, {}) end
  return Advise.Against(item, list, {})
end

-- A bag row from the model. nil when the model is absent or cannot score the piece, so the stand-in weights still run.
function Advise.Fill(live, ctx)
  if not (Advise.Model() and ctx and ctx.link) then return nil end
  local item = Advise.Piece(ctx.link, ctx.lines, ctx.equipLoc, ctx.name)
  item.id = ctx.id or item.id
  if not modelable(item) then return nil end
  local v = Advise.Judge(live, item, ctx.equipLoc, ctx.slots)
  if not v or v.stub then return nil end
  local e = { upgrade = v.upgrade and true or false, tie = v.tie and not v.same or false,
    same = v.same and true or false, model = v, into = v.into, minLevel = ctx.minLevel }
  if not v.upgrade then
    -- #753: a tie inside the margin is sold too: the worn piece stays
    local sale = v.same and v.rows and v.rows[1] and v.rows[1].rule or (e.tie and ((v.rule or "a tie") .. "; the worn one stays") or v.rule)
    e.cmp = { rule = sale, same = e.same or nil, spec = live.GearSpec and live:GearSpec() or nil }
  end
  return e
end

-- #688: a piece the scan ranked below one you own is not an upgrade for the main spec, whatever it beats worn
function Advise.FollowRank(v, id)
  local R = DR.GearRank
  local c = R and R.byId and R.byId[tonumber(id) or -1]
  if not (type(v) == "table" and v.upgrade and c and c.best == false) then return v end
  local spec = R.ActiveSpec and R.ActiveSpec(Advise.Model())
  local key = spec and (spec.key or spec.name)
  local out, anyUp = {}, false
  for k, x in pairs(v) do out[k] = x end
  out.rows = {}
  for i, row in ipairs(v.rows or {}) do
    local r = row
    if r.upgrade and (not key or (r.spec and r.spec.key) == key) then
      r = {}
      for k, x in pairs(row) do r[k] = x end
      r.upgrade = false
    end
    anyUp = anyUp or r.upgrade
    out.rows[i] = r
  end
  out.upgrade = anyUp and true or false
  if not out.upgrade then out.rule = "not an upgrade: a piece you own ranks above it" end
  return out
end

-- #694: the set bonuses wearing the piece breaks or completes ({text, good}): the last scan's, else against what is
-- worn now into one of `slots` (worth from the scan's weights).
function Advise.SetLines(id, slots)
  local R, S = DR.GearRank, DR.GearSets
  if not (S and id) then return {} end
  local c = R and R.byId and R.byId[tonumber(id) or -1]
  local list = c and c.sets
  if not c then
    local worn, get = {}, _G.GetInventoryItemID
    for slot = 1, 19 do
      local ok, i = pcall(function() return get and get("player", slot) end)
      if ok and tonumber(i) then worn[slot] = tonumber(i) end
    end
    list = S.Swap(worn, slots, tonumber(id), R and R.ws, R and R.goal)
  end
  local out = {}
  for _, ch in ipairs(list or {}) do out[#out + 1] = { text = S.Text(ch), good = ch.kind == "completes" } end
  return out
end

function Advise.Hover(live, tt, id, lines)
  if Advise.hovering or not (Advise.Model() and live and tt and id) then return end
  Advise.hovering = true
  local ok, err = pcall(function()
    local _, _, equipLoc = instant(id)
    local slots = live.EQUIP_SLOTS and equipLoc and live.EQUIP_SLOTS[equipLoc]
    if not slots then return end
    local name = type(lines) == "table" and lines[1] and (lines[1].left or lines[1].leftText) or nil
    local okL, _, full = pcall(function() return tt.GetItem and tt:GetItem() end)
    local link = okL and type(full) == "string" and full:find("item:", 1, true) and full or ("item:" .. tostring(id))
    local item = Advise.Piece(link, lines, equipLoc, name)
    local v = Advise.FollowRank(Advise.Judge(live, item, equipLoc, slots), id)
    local ranks = live.ReadRanks and live:ReadRanks(lines, live:GearSpec(), id) or nil
    Advise.Paint(tt, v, ranks)
    local line = DR.GearRank and DR.GearRank.TipLine(id) -- #684: the site's comparison with the slot's best
    if line and DR.Tip and DR.Tip.Line then DR.Tip.Line(tt, line, { 0.8, 0.8, 0.8 }) end
    for _, s in ipairs(DR.Tip and DR.Tip.Line and Advise.SetLines(id, slots) or {}) do
      DR.Tip.Line(tt, s.text, s.good and { 0.3, 1, 0.3 } or { 1, 0.4, 0.4 })
    end
  end)
  Advise.hovering = false
  if not ok and DR.Error then DR:Error("gear hover", err) end
end

-- Dungeon need/greed. false: the model says it is not an upgrade. A table: it is. nil: the model did not see it.
function Advise.Dungeon(itemId, spec)
  local M = Advise.Model()
  if not M then return nil end
  if M.Dungeon then
    local ok, got = pcall(M.Dungeon, M, itemId, spec)
    if not ok or got == nil then return nil end
    if got == false or (type(got) == "table" and (got.upgrade == false or got.tie)) then return false end
    if type(got) == "table" and (got.gain or got.delta or got.upgrade) then
      local gain = tonumber(got.gain or got.delta) or 0
      return { gain = gain, score = gain, slot = got.slot or "gear", src = "model", rule = got.rule }
    end
    return nil
  end
  local live = DR.Live
  if not (live and itemId) then return nil end
  local _, _, equipLoc = instant(itemId)
  local slots = live.EQUIP_SLOTS and equipLoc and live.EQUIP_SLOTS[equipLoc]
  if not slots then return nil end
  local named = live._ and live._.itemFull and live._.itemFull("item:" .. tostring(itemId))
  local item = Advise.Piece("item:" .. tostring(itemId), Advise.ChoiceLines("item:" .. tostring(itemId)), equipLoc, named)
  local v = Advise.Judge(live, item, equipLoc, slots)
  if not v or v.stub then return nil end
  if not v.upgrade then return false end
  return { gain = v.delta or 0, score = v.delta or 0, slot = item.slot, src = "model", rule = v.rule }
end
