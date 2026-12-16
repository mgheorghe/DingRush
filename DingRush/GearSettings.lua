-- Gear settings: what the character told the gear advisor, kept per character in DingRushLog.prefs.gear. Live.lua's advisor
-- and GearReview.lua read them; ui/GearPage.lua and SettingsSchema.lua (group "gear") write them through GS.Set.
local _, DR = ...

local GS = { gen = 0, listeners = {} }
DR.GearSettings = GS

local format, floor, tostring, tonumber, type, pairs, ipairs, pcall = string.format, math.floor, tostring, tonumber, type,
  pairs, ipairs, pcall
local tsort, tconcat = table.sort, table.concat

-- One table for the advisor, the page and the schema. kind check | number (lo..hi, steps = the page's values) | choice (options) | text. cmd: the /dr settings gear word.
GS.DEFS = {
  { key = "spec2", kind = "check", default = true, label = "Keep gear for my second spec", cmd = "spec2",
    tip = "The talent set you do not play now: the best pieces you own for it are kept, never offered for sale." },
  { key = "extra", kind = "check", default = false, label = "Keep a damage set for questing alone", cmd = "extra",
    tip = "A third set: the best damage pieces are kept too, for a tank or a healer who quests alone." },
  { key = "tank", kind = "number", default = 70, lo = 0, hi = 100, steps = { 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 },
    label = "Tank: staying alive, in % (the rest is threat)", cmd = "tank",
    tip = "100: only what keeps you standing counts (Stamina, Defense, armor, Agility). 0: only threat (Strength, attack power, weapon DPS)." },
  { key = "healer", kind = "number", default = 50, lo = 0, hi = 100, steps = { 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 },
    label = "Healer: healing per second, in % (the rest is lasting)", cmd = "healer",
    tip = "100: only healing and spell power count. 0: only what makes the mana last (Intellect, Spirit)." },
  { key = "priority", kind = "choice", default = "questing", cmd = "priority", label = "Score gear for",
    options = { { value = "questing", label = "Questing" }, { value = "dungeon", label = "Dungeons" }, { value = "raid", label = "Raids" } },
    tip = "What every upgrade verdict is scored for (#824). Dungeons and raids score your spec's role: tank, healer or damage." },
  { key = "questMix", kind = "number", default = 0, lo = 0, hi = 100, steps = { 0, 10, 20, 30, 40, 50, 60, 70, 80, 90, 100 },
    label = "Questing in the mix, in % (the rest is dungeons or raids)", cmd = "questmix",
    tip = "With Dungeons or Raids: 70 scores 70% questing and 30% the group content. 0: the group content only." },
  { key = "weights1", kind = "choice", default = "model", cmd = "weights1", label = "Weights of the main spec",
    options = { { value = "model", label = "Worked out" }, { value = "own", label = "My own numbers" } } },
  { key = "weights2", kind = "choice", default = "model", cmd = "weights2", label = "Weights of the second spec",
    options = { { value = "model", label = "Worked out" }, { value = "own", label = "My own numbers" } } },
  { key = "own1", kind = "text", default = "", cmd = "own1", label = "Own numbers of the main spec",
    tip = "Stat=weight, comma between: Stamina=1, Defense=1.5. A stat left out counts 0.", showIf = "weights1" },
  { key = "own2", kind = "text", default = "", cmd = "own2", label = "Own numbers of the second spec",
    tip = "Stat=weight, comma between: Intellect=0.5, Healing=1. A stat left out counts 0.", showIf = "weights2" },
  { key = "keepSpecs", kind = "check", default = true, cmd = "keepspecs", label = "Rule 1: keep the best pieces of each kept spec",
    tip = "A piece the second (or the damage) set wants is kept: no vendor, no auction." },
  { key = "keepOther", kind = "check", default = true, cmd = "keepother", label = "Rule 2: keep what else may be wanted",
    tip = "Pieces of a set you are collecting, and gear to wear in a few levels. Equipment-set pieces and profession tools are always kept." },
  { key = "auction", kind = "check", default = true, cmd = "auction", label = "Rule 3: auction what sells for clearly more",
    tip = "A piece nothing keeps that is not soulbound and fetches clearly more on the auction house gets the coin." },
  { key = "vendor", kind = "check", default = true, cmd = "vendor", label = "Rule 4: vendor the rest",
    tip = "What no rule keeps and the auction does not want gets the red X. Off: it is kept, with no mark to sell." },
  { key = "margin", kind = "number", default = 10, lo = 0, hi = 50, steps = { 0, 5, 10, 15, 20, 30, 40, 50 },
    label = "A piece must beat what you wear by (%)", cmd = "margin",
    tip = "Below it a new piece is no upgrade: a tie or a sidegrade takes a bag slot and adds nothing." },
  { key = "itemTip", kind = "check", default = true, cmd = "itemtip", label = "Item tooltips: item level and a score per spec",
    tip = "Weapons and armor show their item level and what they score for each spec of your class (the same scores the sell advice uses)." },
  { key = "mountSwap", kind = "check", default = true, cmd = "mountswap", label = "Swap in a mount-speed trinket while riding",
    tip = "Mounted and out of combat, a mount-speed trinket (Carrot on a Stick) takes the weaker trinket's slot; on dismount that trinket goes back (after the fight, if you are in one)." },
}
GS.byKey = {}
for _, d in ipairs(GS.DEFS) do GS.byKey[d.key] = d end
-- The rules in the order they run: keep rules before sell rules (#375).
GS.RULES = { "keepSpecs", "keepOther", "auction", "vendor" }

local function stored()
  local p = DR.Prefs and DR.Prefs()
  return type(p) == "table" and type(p.gear) == "table" and p.gear or nil
end

function GS.Get(key)
  local d = GS.byKey[key]
  if not d then return nil end
  local g = stored()
  local v = g and g[key]
  if v == nil then return d.default end
  return v
end
function GS.On(key) return GS.Get(key) == true end
function GS.Rule(key) return GS.Get(key) ~= false end
function GS.SpecKept(n) return n == 1 or GS.Get("spec2") ~= false end
function GS.Margin() return 1 + (tonumber(GS.Get("margin")) or 10) / 100 end

-- What each stat is and costs in item budget. keys: the GetItemStats keys one row stands for; side: the slider that moves it; pawn: the stat's name in a Pawn scale.
GS.STATS = {
  { keys = { "ITEM_MOD_STAMINA_SHORT" }, name = "Stamina", pawn = "Stamina", cost = 1, side = "life",
    why = "10 health a point: the tank's buffer, everyone's margin." },
  { keys = { "ITEM_MOD_STRENGTH_SHORT" }, name = "Strength", pawn = "Strength", cost = 1, side = "threat",
    why = "Attack power (2 a point for a warrior or paladin) and block value." },
  { keys = { "ITEM_MOD_AGILITY_SHORT" }, name = "Agility", pawn = "Agility", cost = 1, side = "life",
    why = "Crit and dodge, armor; attack power for a rogue or hunter." },
  { keys = { "ITEM_MOD_INTELLECT_SHORT" }, name = "Intellect", pawn = "Intellect", cost = 1, side = "mana",
    why = "15 mana a point and spell crit." },
  { keys = { "ITEM_MOD_SPIRIT_SHORT" }, name = "Spirit", pawn = "Spirit", cost = 1, side = "mana",
    why = "Mana and health back out of the fight." },
  { keys = { "ITEM_MOD_ATTACK_POWER_SHORT" }, name = "Attack power", pawn = "Ap", cost = 0.5, side = "threat",
    why = "Melee and ranged damage: 14 points are 1 weapon DPS." },
  { keys = { "ITEM_MOD_SPELL_POWER_SHORT" }, name = "Spell power", pawn = "SpellDamage", cost = 0.86, side = "heal",
    why = "The damage and the healing of every spell, seals and shocks included." },
  { keys = { "ITEM_MOD_SPELL_HEALING_DONE_SHORT", "ITEM_MOD_SPELL_HEALING_DONE" }, name = "Healing", pawn = "Healing",
    cost = 0.45, side = "heal", why = "Healing done by spells only." },
  { keys = { "ITEM_MOD_MANA_REGENERATION_SHORT" }, name = "Mana per 5", pawn = "Mp5", cost = 2.5, side = "mana",
    why = "Mana back every 5 seconds, casting or not." },
  { keys = { "ITEM_MOD_DEFENSE_SKILL_RATING_SHORT" }, name = "Defense", pawn = "DefenseRating", cost = 1.5, side = "life",
    why = "Fewer hits and no crits against you, 0.04% a point." },
  { keys = { "RESISTANCE0_NAME" }, name = "Armor", pawn = "Armor", cost = 0.1, side = "life",
    why = "Less physical damage taken." },
  { keys = { "ITEM_MOD_DAMAGE_PER_SECOND_SHORT" }, name = "Weapon DPS", pawn = "Dps", cost = 7, side = "threat",
    why = "Every swing and strike of the weapon; a point is worth 14 attack power." },
}
local NAMES = {}
for _, s in ipairs(GS.STATS) do NAMES[s.name:lower():gsub("[^%a%d]", "")] = s end
for alias, name in pairs({ ap = "attackpower", sp = "spellpower", heal = "healing", def = "defense", dps = "weapondps",
  weapon = "weapondps", armour = "armor", sta = "stamina", str = "strength", agi = "agility", int = "intellect",
  spi = "spirit" }) do
  NAMES[alias] = NAMES[name]
end

local function weightNum(v)
  local t = format("%.3f", v):gsub("0+$", ""):gsub("%.$", "")
  return t
end

-- "Stamina=1, Defense=1.5" -> {key = weight} and the text in canonical form; nil and a message when it does not read.
function GS.ParseOwn(text)
  text = tostring(text or "")
  if #text > 600 then return nil, "too long" end
  local byStat, seen = {}, 0
  for raw in text:gmatch("[^,;\n]+") do
    local part = raw:gsub("^%s+", ""):gsub("%s+$", "")
    if part ~= "" then
      local n, v = part:match("^(.-)%s*[=:%s]%s*(%-?[%d%.]+)$")
      local stat = n and NAMES[n:lower():gsub("[^%a%d]", "")]
      if not stat then return nil, format("\"%s\" is not Stat=weight with a stat of the list", part) end
      v = tonumber(v)
      if not v or v < 0 or v > 100 then return nil, format("%s: a weight from 0 to 100", stat.name) end
      byStat[stat] = floor(v * 1000 + 0.5) / 1000
      seen = seen + 1
    end
  end
  local out, parts = {}, {}
  for _, s in ipairs(GS.STATS) do
    local w = byStat[s]
    if w then
      parts[#parts + 1] = s.name .. "=" .. weightNum(w)
      for _, k in ipairs(s.keys) do out[k] = w end
    end
  end
  return out, tconcat(parts, ", ")
end

local function weightOf(w, stat)
  for _, k in ipairs(stat.keys) do if w[k] ~= nil then return w[k] end end
  return nil
end
-- A weights table as text (the stats it weighs, in the list's order).
function GS.WeightsText(w)
  local parts = {}
  for _, s in ipairs(GS.STATS) do
    local v = weightOf(w or {}, s)
    if v and v > 0 then parts[#parts + 1] = s.name .. "=" .. weightNum(v) end
  end
  return tconcat(parts, ", ")
end

---------------------------------------------------------------------------
-- The weights the advisor uses
---------------------------------------------------------------------------
local TANK_DEFAULT, HEALER_DEFAULT = 0.7, 0.5
local SIDE_OF = {}
for _, s in ipairs(GS.STATS) do for _, k in ipairs(s.keys) do SIDE_OF[k] = s.side end end

local cache = setmetatable({}, { __mode = "k" })
-- The base table of a role with the tank or healer slider applied: at the default slider the base itself, else a copy
-- with the stats of the side that gains scaled up and the other side's down (both 1 at the default).
function GS.Adjust(base, role)
  if type(base) ~= "table" then return base end
  local up, down, mu, md
  if role == "tank" then
    local a = (tonumber(GS.Get("tank")) or 70) / 100
    up, down, mu, md = "life", "threat", a / TANK_DEFAULT, (1 - a) / (1 - TANK_DEFAULT)
  elseif role == "healer" then
    local h = (tonumber(GS.Get("healer")) or 50) / 100
    up, down, mu, md = "heal", "mana", h / HEALER_DEFAULT, (1 - h) / (1 - HEALER_DEFAULT)
  else
    return base
  end
  if mu == 1 and md == 1 then return base end
  local c = cache[base]
  if c and c.gen == GS.gen and c.role == role then return c.out end
  local out = {}
  for k, v in pairs(base) do
    local side = SIDE_OF[k]
    out[k] = side == up and v * mu or side == down and v * md or v
  end
  cache[base] = { gen = GS.gen, role = role, out = out }
  return out
end

-- #824: what the verdicts are scored for, {{priority, w}} with the shares adding to 1, and its words.
function GS.Mix()
  local p = GS.Get("priority")
  local q = (tonumber(GS.Get("questMix")) or 0) / 100
  if (p ~= "dungeon" and p ~= "raid") or q >= 1 then return { { priority = "questing", w = 1 } } end
  if q <= 0 then return { { priority = p, w = 1 } } end
  return { { priority = "questing", w = q }, { priority = p, w = 1 - q } }
end
-- A preset button: that priority alone (the mix slider back to 0)
function GS.Preset(priority)
  GS.Set("questMix", nil)
  return GS.Set("priority", priority)
end
function GS.MixLabel(mix)
  mix = mix or GS.Mix()
  if #mix == 1 then return mix[1].priority end
  local parts = {}
  for i, m in ipairs(mix) do parts[i] = format("%d%% %s", floor(m.w * 100 + 0.5), m.priority) end
  return tconcat(parts, " / ")
end

-- The character's own numbers of kept spec n (1 or 2) as a weights table, or nil (worked out, none typed, unreadable).
local ownCache = {}
function GS.Own(n)
  if GS.Get("weights" .. n) ~= "own" then return nil end
  local text = GS.Get("own" .. n)
  if text == "" then return nil end
  local c = ownCache[n]
  if c and c.text == text then return c.w end
  local w = GS.ParseOwn(text)
  ownCache[n] = { text = text, w = w }
  return w
end

-- What the advisor weighs for kept spec n: own numbers, else base at the sliders.
function GS.Weights(n, base, role)
  return (n and GS.Own(n)) or GS.Adjust(base, role)
end

-- The rows of a weights table for the page: {name, weight, per (weight per budget point), tier, why}, best first. Tier by
-- #375: main at least half of the best weight per budget point, secondary a fifth, minor a twentieth, else no use.
function GS.Rows(w)
  local rows, best = {}, 0
  for _, s in ipairs(GS.STATS) do
    local v = weightOf(w or {}, s)
    if v and v > 0 then
      local per = v / s.cost
      if per > best then best = per end
      rows[#rows + 1] = { name = s.name, weight = v, per = per, why = s.why, side = s.side }
    end
  end
  for _, r in ipairs(rows) do
    local f = best > 0 and r.per / best or 0
    r.tier = f >= 0.5 and "main" or f >= 0.2 and "secondary" or f >= 0.05 and "minor" or "none"
  end
  tsort(rows, function(a, b) if a.per ~= b.per then return a.per > b.per end return a.name < b.name end)
  return rows
end

-- The advisor and the bags look again at once; listeners (the page) hear which key moved.
function GS.Changed(key)
  GS.gen = GS.gen + 1
  local L = DR.Live
  if L then
    L.gearDirty, L.adviceHold = true, {}
    if L.ScanGear and not (InCombatLockdown and InCombatLockdown()) then
      local ok, err = pcall(L.ScanGear, L, GetTime and GetTime() or 0)
      if not ok then DR:Error("gear settings scan", err) end
    end
  end
  local UI = DR.UI
  if UI and UI.RepaintBags then pcall(UI.RepaintBags, UI) end
  for _, fn in ipairs(GS.listeners) do
    local ok, err = pcall(fn, key)
    if not ok then DR:Error("gear settings listener", err) end
  end
end
function GS.OnChange(fn) GS.listeners[#GS.listeners + 1] = fn end

-- The weights text to start own numbers from: what the advisor works out for kept spec n now.
local function modelText(n)
  local sp = GS.Specs and GS.Specs()[n]
  return sp and sp.model and GS.WeightsText(sp.model) or ""
end

-- Set a setting (nil: back to the default). -> true, or false and why.
function GS.Set(key, v)
  local d = GS.byKey[key]
  if not d then return false, "not a gear setting" end
  if v == nil then v = d.default end
  if d.kind == "check" then
    if type(v) ~= "boolean" then return false, "on or off" end
  elseif d.kind == "number" then
    v = tonumber(v)
    if not v or v ~= floor(v) or v < d.lo or v > d.hi then return false, format("a whole number from %d to %d", d.lo, d.hi) end
  elseif d.kind == "choice" then
    local ok = false
    for _, o in ipairs(d.options) do if o.value == v then ok = true end end
    if not ok then return false, "not one of its options" end
  else
    if type(v) ~= "string" then return false, "a text" end
    if v ~= "" then
      local w, canon = GS.ParseOwn(v)
      if not w then return false, canon end
      v = canon
    end
  end
  if type(DingRushLog) ~= "table" then return false, "no saved variables yet" end
  local n = key:match("^weights(%d)$")
  local p = DR.Prefs()
  p.gear = type(p.gear) == "table" and p.gear or {}
  if n and v == "own" and GS.Get("own" .. n) == "" then -- a start from the worked-out numbers, never an empty table
    local text = modelText(tonumber(n))
    p.gear["own" .. n] = text ~= "" and text or nil
  end
  if v == d.default then p.gear[key] = nil else p.gear[key] = v end -- (a false is a value, not "unset")
  if next(p.gear) == nil then p.gear = nil end
  GS.Changed(key)
  return true
end

---------------------------------------------------------------------------
-- The kept specs and their weights, for the page
---------------------------------------------------------------------------
local PURPOSE = { tank = "tank set: staying alive and holding threat", healer = "healing set: healing and lasting",
  dps = "damage set: killing fast" }
local function specEntry(n, label, role, weights, model, extra)
  local own = n and GS.Get("weights" .. n) == "own" and GS.Own(n) ~= nil
  local e = { n = n, label = label, role = role, purpose = PURPOSE[role] or "set", weights = weights, model = model,
    source = own and "own" or "model", rows = GS.Rows(weights) }
  for k, v in pairs(extra or {}) do e[k] = v end
  return e
end

-- {[1] = main spec, [2] = second spec or {n = 2, missing = true}, [3] = the damage set when on}: what each keeps gear for.
function GS.Specs()
  local out = {}
  local L, GR = DR.Live, DR.GearReview
  if not (L and L.GearWeightsModel) then return out end
  local model, role = L:GearWeightsModel()
  local tree = L.ActiveTree and L.ActiveTree() or (L.route and L.route.spec)
  out[1] = specEntry(1, tostring(tree or "your talents"):gsub("_", " "), role, L:GearWeights(), model)
  if GS.SpecKept(2) then
    local off = GR and GR.OffspecInfo and GR.OffspecInfo(L)
    out[2] = off and specEntry(2, off.label, off.role, off.weights, off.model) or { n = 2, missing = true }
  end
  local ex = GS.On("extra") and GR and GR.ExtraInfo and GR.ExtraInfo(L, role)
  if ex then out[3] = specEntry(nil, ex.label, ex.role, ex.weights, ex.weights, { extra = true, tree = tree }) end
  -- #391: how far the gear check got with each one (the damage set is the main tree questing alone)
  local Math, cls = DR.GearMath, select(2, UnitClass("player"))
  for _, e in pairs(out) do
    if not e.missing and Math and Math.Confidence then
      e.checked, e.checkedWord = Math.Confidence(cls, e.tree or e.label, e.role)
    end
  end
  return out
end

-- ( Pawn: v1: "DingRush <label>": Stamina=1, ... ); the DingRush string is DRS1 with the gear entries of the settings schema.
function GS.PawnScale(sp)
  if not (sp and sp.weights) then return nil end
  local parts = {}
  for _, s in ipairs(GS.STATS) do
    local v = weightOf(sp.weights, s)
    if v and v > 0 then parts[#parts + 1] = s.pawn .. "=" .. weightNum(v) end
  end
  if #parts == 0 then return nil end
  return format("( Pawn: v1: \"DingRush %s\": %s )", tostring(sp.label):gsub("[\"]", ""), tconcat(parts, ", "))
end

-- The strings of this character's gear settings (one, or parts) with the class they are for: -> parts, or nil and why.
function GS.Export()
  local Sch, Text = DR.SettingsSchema, DR.Text
  if not (Sch and Text and Text.Pack) then return nil, "the text formats are not loaded" end
  local obj = { v = Sch.VERSION, class = Sch.Identity().class }
  for _, e in ipairs(Sch.Entries()) do
    if e.group == "gear" then obj[e.key] = e.get() end
  end
  local parts, code = Text.Pack("DRS1", { v = 1, settings = obj })
  if not parts then return nil, Text.MESSAGES and Text.MESSAGES[code] or tostring(code) end
  return parts
end

-- Read a pasted DRS1 for the page: {obj (the gear entries and the class), rows (what would change), problems, ignored
-- (entries that are not gear: left alone)} or {msg}.
function GS.ReadImport(text)
  local Sch, Text = DR.SettingsSchema, DR.Text
  if not (Sch and Text and Text.ReadSettings) then return { msg = "the text formats are not loaded" } end
  local v, code, msg = Text.ReadSettings(text)
  if not v then return { msg = msg or code } end
  local obj, ignored = { v = v.settings.v }, 0
  for k, x in pairs(v.settings) do
    local e = Sch.Entry(k)
    if k == "class" or (e and e.group == "gear") then obj[k] = x
    elseif k ~= "v" then ignored = ignored + 1 end
  end
  local rows, problems = Sch.Diff(obj)
  local blocking
  for _, p in ipairs(problems) do if Sch.BLOCKING[p.kind] then blocking = p break end end
  return { obj = obj, rows = rows, problems = problems, ignored = ignored, blocking = blocking }
end

-- Apply a read import through the settings' own setters. -> number of changes, or nil and why.
function GS.ApplyImport(state)
  local Sch = DR.SettingsSchema
  if not (state and state.obj and Sch) then return nil, "nothing to apply" end
  if state.blocking then return nil, state.blocking.why end
  local changes, problems = Sch.Apply(state.obj)
  if #changes == 0 and problems[1] then return nil, problems[1].why end
  return #changes
end
