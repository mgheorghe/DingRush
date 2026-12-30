-- Gear advise (#384): the upgrade, the per-spec tooltip and the reward pick, from one model call on DR.GearModel
-- (#383). Without that model the answer is a stub and the stand-in weights of gear/live/Gear.lua answer.
local _, DR = ...

local Advise = {}
DR.GearAdvise = Advise

local format, abs, floor = string.format, math.abs, math.floor
local ICON = { tank = "shield", dps = "sword", healer = "cross", heal = "cross" }
local STAT, SLOT = DR.Names.API, DR.Names.LOC_SLOT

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
  local small = row.upgrade and (row.delta or 0) < 5e-4 -- #1385: a gain that would read "+0.0%"
  if small and row.empty then return format("upgrade for %s, fills an empty slot", name) end
  if small and row.wins then return format("a small upgrade for %s: %s", name, row.wins) end
  local gain = small and "under +0.1%" or pct(row.delta)
  if row.upgrade and row.empty then return format("upgrade for %s, %s, fills an empty slot", name, gain) end
  if row.upgrade then return format("upgrade for %s, %s", name, gain) end
  return format("not an upgrade for %s, %s", name, pct(row.delta))
end

-- #1012: the model's call with a job's pause, under GearRank.PcallY (a yield crosses it); no pause: a plain pcall
local function pcallP(pause)
  local R = pause and DR.GearRank
  if R and R.PcallY then return R.PcallY, pause end
  return pcall, nil
end

-- One spec. worn nil is an empty slot. opts.loadout is {main, off}: a two-hander against one-hand plus off-hand.
-- opts.pause: called between the model's goals (a job's yield)
function Advise.One(spec, item, worn, opts)
  local M = Advise.Model()
  if not M then return stubRow(spec, "the gear model is not loaded (#383)") end
  opts = opts or {}
  local ok, got
  local pc, pause = pcallP(opts.pause)
  if opts.loadout then
    if not M.Loadout then return stubRow(spec, "a one-hand and off-hand against a two-hander needs the model (#383)") end
    ok, got = pc(M.Loadout, M, spec, item, opts.loadout, opts.mix, opts.quick, pause)
  elseif M.Compare then
    ok, got = pc(M.Compare, M, spec, item, worn, opts.mix, opts.quick, pause)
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
  local S = DR.GearSituational -- #938: equal but for more resistance: the resistance wins
  local more = S and worn and not opts.loadout and delta and abs(delta) < 1e-9 and S.Points(item) - S.Points(worn) or 0
  if more > 0 then tie, same, upgrade, delta = false, false, true, more * S.K.RES_TIE / 100 end
  local Ed = DR.GearEdge -- #1385: strictly better wins inside the margin, unless the model is against it
  local wins = Ed and not upgrade and not opts.loadout and delta and delta > -1e-9 and Ed.Wins(item, worn) or nil
  if wins then tie, same, upgrade = false, false, true end
  local row = { upgrade = upgrade, tie = tie, same = same, delta = delta, parts = parts, stub = false, wins = wins,
    spec = Advise.Spec(spec), margin = margin, empty = worn == nil and not opts.loadout,
    mix = type(got.mix) == "table" and got.mix or nil, mixLabel = type(got.label) == "string" and got.label or nil }
  row.rule = more > 0 and "the same stats with more resistance" or Advise.RowRule(row)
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

-- The verdict of its rows, one per spec. upgrade is true only when a spec gains by at least the margin. A tie is never an upgrade.
function Advise.Sum(rows)
  local anyUp, anyTie, anyLoss, allSame, best, stub = false, false, false, #rows > 0, nil, false
  for _, row in ipairs(rows) do
    if row.stub then stub = true end
    if not row.same then allSame = false end
    if row.upgrade then
      anyUp = true
      if not best or (row.delta or 0) > (best.delta or 0) then best = row end
    elseif row.tie then
      anyTie = true
    else
      anyLoss = true
    end
  end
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

-- Every kept spec against `worn`
function Advise.Decide(item, worn, opts)
  opts = opts or {}
  local rows = {}
  for i, spec in ipairs(kept(opts)) do
    rows[i] = Advise.One(spec, item, worn, opts)
    if opts.pause then opts.pause() end -- (#1012: the bag scan's job yields between model calls, outside their pcall)
  end
  return Advise.Sum(rows)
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

-- #1298: under an upgrade's verdict, what it comes from where that is not the stats alone: "From stats +1.0%, weapon +2.7%"
function Advise.Brief(verdict)
  local row = type(verdict) == "table" and verdict.upgrade and verdict.rows and verdict.rows[1]
  local p = row and row.upgrade and row.parts
  if not (p and row.delta and abs((tonumber(p.stats) or 0) - row.delta) >= 5e-4) then return {} end
  local out = {}
  for _, k in ipairs({ "stats", "weapon", "proc" }) do
    local d = tonumber(p[k]) or 0
    if abs(d) >= 5e-4 then out[#out + 1] = k .. " " .. pct(d) end
  end
  return #out > 0 and { "From " .. table.concat(out, ", ") } or {}
end

-- The verdict in a few words, for a tooltip whose rows have the numbers
local SHORT = { ["a tie: under the margin, not an upgrade"] = "a tie, not an upgrade",
  ["not an upgrade: a piece you own ranks above it"] = "you own a better one" }

-- scored: the score rows are drawn too (gear/Tip.lua): their numbers are not said twice; grey: a piece not in Forever yet (#1184)
function Advise.Paint(tt, verdict, ranks, scored, grey)
  if not (tt and tt.AddLine and DR.Tip and DR.Tip.Line) then return nil end
  local view = Advise.View(verdict, nil, ranks)
  if scored then
    local rule, empty = (SHORT[view.rule] or view.rule):gsub(", [+-]%d+%.%d%%", ""):gsub(", under %+0%.1%%", "")
      :gsub(", fills an empty slot$", "")
    view.lines, view.tip = Advise.Brief(verdict), "DingRush: " .. rule
    if empty > 0 then table.insert(view.lines, 1, "Fills an empty slot") end
  else
    for _, text in ipairs(view.lines) do DR.Tip.Line(tt, text, grey) end
  end
  DR.Tip.Line(tt, view.tip, grey or view.upgrade and { 0.3, 1, 0.3 } or { 0.45, 0.75, 1 })
  if scored then for _, text in ipairs(view.lines) do DR.Tip.Line(tt, text, grey) end end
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
  local E = DR.GearMath and DR.GearMath.Effects
  if E and E.Absorbs(text) then return end -- #893: priced by the item's effects, not as a damage roll
  local rec = E and E.ReadLine(text)
  if rec and not rec.on then return end -- #897: a stat Equip line (spell power, dodge, hit) is an effect, no proc
  local low = text:lower()
  if not rec and text:find("^%s*Equip:") and not (low:find("chance", 1, true) or low:find("when struck", 1, true)
    or low:find("every time you block", 1, true)) then return end -- #898 G6: an unread Equip line is no proc
  local proc = item.proc or { src = "tooltip", text = text }
  local mn, mx = text:match("(%d+)%s+to%s+(%d+)")
  if mn then proc.min, proc.max = tonumber(mn), tonumber(mx) end
  local school = text:match("(%a+) damage")
  if school then proc.school = school:lower() end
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
  local speed, dps, dmin, dmax, block
  for _, l in ipairs(lines or {}) do
    local t, r = side(l)
    speed = speed or tonumber(r:match("Speed%s+(%d+%.?%d*)") or t:match("Speed%s+(%d+%.?%d*)"))
    dps = dps or tonumber(t:match("%((%d+%.?%d*)%s+damage per second%)"))
    if not dmin then dmin, dmax = t:match("^%s*(%d+)%s*%-%s*(%d+)%s+%a*%s*Damage") end
    if t:find("Chance on hit:") or t:find("^%s*Equip:") then noteProc(item, t) end
    if equipLoc == "INVTYPE_SHIELD" then block = block or tonumber(t:match("^%s*(%d+)%s+Block%s*$")) end -- #897
  end
  local seen = {}
  for k, v in pairs(type(stats) == "table" and stats or {}) do
    if type(v) == "number" then
      if STAT[k] then seen[STAT[k]] = true end
      if k == "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" then dps = dps or v
      elseif k == "RESISTANCE0_NAME" then item.armor = v
      elseif k == "ITEM_MOD_BLOCK_VALUE_SHORT" then item.block_value = v
      elseif STAT[k] then item.stats[STAT[k]] = v end
    end
  end
  local E = DR.GearMath and DR.GearMath.Effects -- #684: "+8 Strength" from the tooltip, which shows the random suffix
  for k, n in pairs(E and E.LineStats and E.LineStats(lines, seen) or {}) do item.stats[k] = (item.stats[k] or 0) + n end
  if speed then
    if not dps and dmin and dmax then dps = (tonumber(dmin) + tonumber(dmax)) / 2 / speed end
    item.weapon = { speed = speed, dps = dps, min = tonumber(dmin), max = tonumber(dmax) }
    local kind = DR.GearMath and DR.GearMath.WeaponKind -- #898 G2: the same reader as the worn weapon
    local skill, hands = nil, nil
    if kind then skill, hands = kind(lines) end
    item.weapon.skill = skill
    if hands == "2h" then item.hands = "2h" end
  end
  local E = DR.GearMath and DR.GearMath.Effects
  if E then E.Attach(item, lines) end -- #693
  if E and E.Settle then -- #898 G3: the Equip line's stat is the tooltip's
    E.Settle(item.stats, item.effects)
    item.block_value = E.BlockValue(item.block_value, block, item.effects)
  else
    item.block_value = item.block_value or block
  end
  return item
end

local function instant(id)
  local f = DR.Live and DR.Live._ and DR.Live._.itemInstant
  if not f then return nil end
  local ok, classID, sub, equipLoc = pcall(f, id)
  if not ok then return nil end
  return classID, sub, equipLoc
end

function Advise.LinkStats(link) return DR.ItemStats(link) end

function Advise.Piece(link, lines, equipLoc, name)
  local stats = Advise.LinkStats(link)
  local item = Advise.Read(lines, stats, equipLoc, name)
  item.link = link
  if type(link) == "string" then item.id = tonumber(link:match("item:(%d+)")) end
  local sub = item.weapon and DR.GearMath and DR.GearMath.WeaponSubclass -- #898 G2: the client's subclass first
  if sub and item.id then
    local skill, hands = sub(instant(item.id))
    if skill then item.weapon.skill = skill end
    if hands == "2h" then item.hands = "2h" end
  end
  return DR.GearKnown and DR.GearKnown.Apply(item, link, stats, lines) or item -- #1046: the catalog's numbers when it has the piece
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
  if item.weapon or item.shield or (tonumber(item.armor) or 0) > 0 or item.proc or item.effects or item.procs
    or (item.use and item.use[1]) or (item.equip and item.equip[1]) then return true end
  for _, v in pairs(item.stats or {}) do
    if type(v) == "number" and v ~= 0 then return true end
  end
  return false
end

-- The worn piece in an inventory slot, or nil when that slot is empty.
-- held: the pieces already read, by slot (#1012: one read per slot for a piece, or for a whole scan); nil: read now
function Advise.Hand(live, slot, held)
  if held then
    local h = held[slot]
    if h == nil then h = Advise.Hand(live, slot) or false; held[slot] = h end
    return h or nil
  end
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
-- (Hand is nil exactly when the slot has no link)
local function unread(live, slot, held)
  local hand = Advise.Hand(live, slot, held)
  return hand ~= nil and not modelable(hand)
end

function Advise.WantsLoadout(equipLoc, live, held)
  if equipLoc == "INVTYPE_2HWEAPON" then
    return Advise.Hand(live, 16, held) ~= nil or Advise.Hand(live, 17, held) ~= nil
  end
  if equipLoc == "INVTYPE_WEAPON" or equipLoc == "INVTYPE_WEAPONMAINHAND"
    or equipLoc == "INVTYPE_WEAPONOFFHAND" or equipLoc == "INVTYPE_SHIELD" or equipLoc == "INVTYPE_HOLDABLE" then
    local main = Advise.Hand(live, 16, held)
    return main and main.hands == "2h" or false
  end
  return false
end

function Advise.Targets(live, equipLoc, slots, held)
  if equipLoc ~= "INVTYPE_WEAPON" then return slots end
  local off = Advise.Hand(live, 17, held)
  local loc = off and off.equipLoc
  if loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND" then return { 16, 17 } end
  return { 16 }
end

function Advise.Against(item, list, opts)
  local emptyUp, wornUp, fallback
  local each = {} -- the answer per slot (#971)
  for i, row in ipairs(list or {}) do
    local v = Advise.Decide(item, row.item, opts)
    v.into = row.slot
    each[i] = { into = v.into, rows = v.rows }
    if not row.item then
      if v.upgrade then emptyUp = emptyUp or v end
      fallback = fallback or v
    elseif v.upgrade and (not wornUp or (v.delta or 0) > (wornUp.delta or -1e9)) then
      wornUp = v
    else
      fallback = fallback or v
    end
  end
  local best = emptyUp or wornUp or fallback
  if best then best.each = each end
  return best
end

-- A weapon or armour type the class can never learn (gear/ClassUse.lua): no spec's verdict, never an upgrade.
function Advise.Never(item)
  local CU = DR.GearClassUse
  local ref = type(item) == "table" and (item.link or item.id) or item
  return CU and ref and CU.Never(ref) or false
end
-- #1184: the site's line for a piece whose only sources are raids Forever has not opened (gear/NotYetData.lua), else nil;
-- a place whose date has come is open. One lookup for any other item.
function Advise.NotYet(id)
  local N = DR.GearNotYet
  local p = N and N.places[N.items[tonumber(id) or 0] or 0]
  if not p then return nil end
  local day = p.opens and _G.date and _G.date("%Y-%m-%d")
  if day and p.opens <= day then return nil end
  return p.line
end
local NEVER = "not for your class: it can never use this type"
local function neverVerdict()
  return { upgrade = false, tie = false, same = false, rows = {}, rule = NEVER, never = true, margin = Advise.Margin() }
end

-- The one call the bag scan, the tooltip and the reward pick share.
-- nil: a worn slot is equipped but the model cannot read it, so the stand-in weights answer.
-- pause: a job's, between goals; specs, quick: these specs, the change alone; held: worn reads kept (Advise.Hand)
local function asWorn(live, item, equipLoc, slots, pause, specs, quick, held)
  if Advise.Never(item) then return neverVerdict() end
  held = held or {}
  if Advise.WantsLoadout(equipLoc, live, held) then
    if unread(live, 16, held) or unread(live, 17, held) then return nil end
    local R = DR.GearRank
    local v = Advise.Decide(item, nil, { loadout = { main = Advise.Hand(live, 16, held), off = Advise.Hand(live, 17, held),
      partners = R and R.OneHanders and R.OneHanders() or nil },
      pause = pause, specs = specs, quick = quick })
    v.into = 16
    return v
  end
  local list = {}
  for _, sl in ipairs(Advise.Targets(live, equipLoc, slots, held) or {}) do
    if unread(live, sl, held) then return nil end
    list[#list + 1] = { slot = sl, item = Advise.Hand(live, sl, held) }
  end
  if #list == 0 then return Advise.Decide(item, nil, { pause = pause, specs = specs, quick = quick }) end
  return Advise.Against(item, list, { pause = pause, specs = specs, quick = quick })
end

-- #1253: a verdict with its main-spec row against the main spec's own pieces (st: GearOffSpec.state), not off-spec gear worn
function Advise.Rebase(live, v, st, item, equipLoc, slots, pause, specs, quick)
  local Off = DR.GearOffSpec
  if not (Off and st) then return v end
  return Off.Verdict(v, st, item, equipLoc, slots, specs, function(some, held)
    return asWorn(live, item, equipLoc, slots, pause, some, quick, held)
  end)
end

function Advise.Judge(live, item, equipLoc, slots, pause, specs, quick, held)
  local v = asWorn(live, item, equipLoc, slots, pause, specs, quick, held)
  return Advise.Rebase(live, v, DR.GearOffSpec and DR.GearOffSpec.state, item, equipLoc, slots, pause, specs, quick)
end

-- A bag row from the model, against what is worn (GearRank.Run rebases it, #1253). nil when the model is absent or cannot score the piece, so the stand-in weights still run.
function Advise.Fill(live, ctx)
  if not (Advise.Model() and ctx and ctx.link) then return nil end
  local item = Advise.Piece(ctx.link, ctx.lines, ctx.equipLoc, ctx.name)
  item.id = ctx.id or item.id
  if not modelable(item) then return nil end
  local v = asWorn(live, item, ctx.equipLoc, ctx.slots, ctx.pause, nil, nil, ctx.held)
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
  Advise.hovering, Advise.after = true, nil
  local after = { id = id }
  local ok, err = pcall(function()
    local _, _, equipLoc = instant(id)
    local slots = live.EQUIP_SLOTS and equipLoc and live.EQUIP_SLOTS[equipLoc]
    if not slots then return end
    local name = type(lines) == "table" and lines[1] and (lines[1].left or lines[1].leftText) or nil
    local okL, _, full = pcall(function() if tt.GetItem then return tt:GetItem() end end)
    local link = okL and type(full) == "string" and full:find("item:", 1, true) and full or ("item:" .. tostring(id))
    local item = Advise.Piece(link, lines, equipLoc, name)
    local ranks = live.ReadRanks and live:ReadRanks(lines, live:GearSpec(), id) or nil
    local G = DR.GearSettings
    local P = DR.GearPair
    local side = P and P.WornLines(link, slots)
    if side then -- #971: a worn ring or trinket says which of the two to replace, no verdict against itself
      P.Paint(tt, side)
      local quest = Advise.QuestLine(ranks)
      if quest then DR.Tip.Line(tt, quest, { 0.7, 0.7, 0.7 }) end
    elseif not (G and G.ShowPve) or G.ShowPve() then
      local T = DR.GearTip
      local worn = T and T.WornAt(link, slots)
      local v = not worn and Advise.Judge(live, item, equipLoc, slots) or nil
      Advise.shown = v and { link = link, v = v } or nil -- (the score line's numbers: gear/Tip.lua)
      local scored = T and T.On() and v and not v.stub and not (G and G.Own(1)) -- (own weights: another number)
      if worn and T.On() then -- #1047: no verdict against itself: the score line says what it adds
        local quest = Advise.QuestLine(ranks)
        if quest then DR.Tip.Line(tt, quest, { 0.7, 0.7, 0.7 }) end
      else
        v = v or Advise.Judge(live, item, equipLoc, slots)
        Advise.Paint(tt, Advise.FollowRank(v, id), ranks, scored, Advise.NotYet(id) and DR.Tip.GREY or nil)
      end
      for _, l in ipairs(P and P.NewLines(v, slots) or {}) do after[#after + 1] = l end
      for _, l in ipairs(DR.GearRank and not (v and v.never) and DR.GearRank.TipLines(id) or {}) do after[#after + 1] = l end -- #684
    else -- #950: no PvE score; GearQuest's rank is its own
      local quest = Advise.QuestLine(ranks)
      if quest and DR.Tip and DR.Tip.Line then DR.Tip.Line(tt, quest, { 0.7, 0.7, 0.7 }) end
    end
    for _, s in ipairs(DR.Tip and DR.Tip.Line and Advise.SetLines(id, slots) or {}) do
      after[#after + 1] = { s.text, s.good and { 0.3, 1, 0.3 } or { 1, 0.4, 0.4 } }
    end
    if DR.GearTip and DR.GearTip.On() then Advise.after = after -- (drawn by gear/Tip.lua, under the score rows)
    else for _, l in ipairs(after) do DR.Tip.Line(tt, l[1], l[2]) end end
  end)
  Advise.hovering = false
  if not ok and DR.Error then DR:Error("gear hover", err) end
end

-- Dungeon need/greed. false: the model says it is not an upgrade. A table: it is. nil: the model did not see it.
-- spec: the one judged (a tree name, "protection"); its own row only, so the roll line and the tooltip's cell agree.
-- pause: a job's, between the model's goals (#1012)
function Advise.Dungeon(itemId, spec, pause)
  local M = Advise.Model()
  if not M then return nil end
  if Advise.Never(itemId) then return false end
  if M.Dungeon then
    local pc, p = pcallP(pause)
    local ok, got = pc(M.Dungeon, M, itemId, spec, p)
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
  local one = spec and M.SpecOf and select(2, pcall(M.SpecOf, spec)) or nil
  local v = Advise.Judge(live, item, equipLoc, slots, pause, type(one) == "table" and { one } or nil)
  if not v or v.stub then return nil end
  if not v.upgrade then return false end
  return { gain = v.delta or 0, score = v.delta or 0, slot = item.slot, src = "model", rule = v.rule }
end
