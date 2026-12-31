-- Off-spec gear worn (#1253): which worn pieces are the other kept spec's, and the best other main-spec piece owned that
-- the main spec's numbers are measured against then. Nothing off-spec worn: every number is the worn piece's, as ever.
local _, DR = ...

local Off = {}
DR.GearOffSpec = Off

local ipairs, pairs, pcall, tonumber, tostring, type = ipairs, pairs, pcall, tonumber, tostring, type
local HANDS = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true,
  INVTYPE_2HWEAPON = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local OFF_HAND = { INVTYPE_WEAPONOFFHAND = true, INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true }
local TWO = "INVTYPE_2HWEAPON"
local ROLE_WORD = { { "tank", "tank" }, { "heal", "healer" }, { "dps", "dps" }, { "damage", "dps" } }

-- The specs an equipment set's name says, {[tree or role] = true}: "Prot" the tree, "Heal" the role; empty for "Set 1"
function Off.Keys(name, cls)
  local trees, roles, out = {}, {}, {}
  for t in tostring(name or ""):lower():gmatch("%a+") do
    local role
    for _, w in ipairs(ROLE_WORD) do if t:sub(1, #w[1]) == w[1] then role = w[2] end end
    if role then roles[role] = true
    else
      for _, s in ipairs(DR.Names.SPECS[cls] or {}) do
        if t == s[2]:lower() or (#t >= 3 and s[1]:sub(1, #t) == t) then trees[s[1]] = true end
      end
    end
  end
  for k in pairs(next(trees) and trees or roles) do out[k] = true end
  return out
end

-- Whether a worn piece is another spec's by the equipment sets {{keys, ids = {[item] = true}}}. who: {tree, role} judged.
-- One in a set of `who`, or in a set whose name says no spec, is not. Without a set for `who` its kind must say it too:
-- unfit() is true when the role has no use for the piece (the website can't tell: nil).
function Off.IsOff(sets, id, who, unfit)
  local own, other = false, false
  for _, s in ipairs(sets or {}) do
    local mine = s.keys[who.tree] or s.keys[who.role] or false
    own = own or mine
    if s.ids[id] then
      if mine or not next(s.keys) then return false end
      other = true
    end
  end
  return other and (own or (unfit and unfit()) or false)
end

-- The game's equipment sets {{keys, ids}} in the manager's order; nil when this client has none to ask
function Off.Sets()
  local ES = _G.C_EquipmentSet
  if not (ES and ES.GetEquipmentSetIDs and ES.GetEquipmentSetInfo and ES.GetItemIDs) then return nil end
  local okC, _, cls = pcall(UnitClass, "player")
  local ok, list = pcall(ES.GetEquipmentSetIDs)
  local out = {}
  for _, set in ipairs(ok and type(list) == "table" and list or {}) do
    local okN, name = pcall(ES.GetEquipmentSetInfo, set)
    local okI, items = pcall(ES.GetItemIDs, set)
    local ids = {}
    for _, id in pairs(okI and type(items) == "table" and items or {}) do
      if type(id) == "number" and id > 1 then ids[id] = true end -- (0 or less: an empty or ignored slot)
    end
    out[#out + 1] = { keys = Off.Keys(okN and name or "", okC and cls or nil), ids = ids }
  end
  return out
end

-- The same for the upload, {{{key...}, {item id...}}}, sorted; never the names. {} for a character with one spec.
function Off.Export()
  local sets = Off.Sets()
  if not sets then return nil end
  local GR, out = DR.GearReview, {}
  if not (GR and GR.OffspecWho and GR.OffspecWho(DR.Live)) then return out end
  for _, s in ipairs(sets) do
    local keys, ids = {}, {}
    for k in pairs(s.keys) do keys[#keys + 1] = k end
    for id in pairs(s.ids) do ids[#ids + 1] = id end
    table.sort(keys)
    table.sort(ids)
    if #ids > 0 then out[#out + 1] = { keys, ids } end
  end
  return out
end

-- The inventory slots whose worn piece is the other kept spec's, {[slot] = true}; nil: none, or one spec only
local function wornOff(spec)
  local GR = DR.GearReview
  if not (spec and spec.key and GR and GR.OffspecWho and GR.OffspecWho(DR.Live)) then return nil end
  local who = { tree = spec.picked and spec.picked.short or tostring(spec.key):lower(), role = spec.role }
  local sets, out = Off.Sets(), {}
  for slot = 1, 18 do
    local ok, link = pcall(DR.WornLink, slot)
    local id = ok and link and tonumber(tostring(link):match("item:(%d+)"))
    if id then
      local function unfit() return GR.Unfit(link, who.role) end
      if Off.IsOff(sets, id, who, unfit) or (GR.OtherWore(link) and unfit()) then out[slot] = true end
    end
  end
  return next(out) and out or nil
end

-- The last scan's {all = GearRank's candidates, off, two (the worn two-hander), dual, spec, sig}; nil while nothing off-spec is worn
Off.state = nil

-- Marks the off-spec worn candidates of a scan; its state, or nil when there are none
function Off.Mark(all, spec, dual)
  local off = wornOff(spec)
  if not off then return nil end
  local any, two, sig = false, nil, { tostring(spec.key) }
  for _, c in ipairs(all) do
    local slot = c.where == "worn" and tonumber(tostring(c.key):match("^worn:(%d+)"))
    c.offSpec = slot and off[slot] or nil
    any = any or c.offSpec
    two = two or (c.offSpec and c.loc == TWO and c) or nil
    sig[#sig + 1] = c.key .. "=" .. tostring(c.link) .. (c.offSpec and "*" or "")
  end
  return any and { all = all, off = off, dual = dual, two = two, spec = spec, sig = table.concat(sig, ";") } or nil
end

-- What the best piece c of a group (GearRank.Pick's order) is measured against: the weakest worn one, or, when that is
-- off-spec, the best other piece owned (then true too), if any; a two-hander only with a two-hander. two: the worn
-- off-spec two-hander, which holds the off hand's place too.
function Off.Baseline(list, c, two)
  local worn
  for i = #list, 1, -1 do
    if list[i].where == "worn" and list[i] ~= c then worn = list[i] break end
  end
  local place = worn or (OFF_HAND[c.loc] and two) or nil
  if c.where == "worn" or not (place and place.offSpec) then return worn, false end
  for _, o in ipairs(list) do
    if o ~= c and not o.best and not o.offSpec and (o.loc == TWO) == (c.loc == TWO) then return o, true end
  end
  return worn, false
end

local function inSlot(c, slot)
  local it = {}
  for k, v in pairs(c.item) do it[k] = v end
  it.inv = slot
  return it
end

-- The scan's candidate that is this very item (its link, else its id), or nil
local function find(st, item)
  local same
  for _, c in ipairs(st.all) do
    if c.where ~= "worn" and c.link and c.link == item.link then return c end
    if c.where ~= "worn" and item.id and tonumber(c.id) == item.id then same = same or c end
  end
  return same
end

-- The main spec's own pieces in the off-spec slots a new one could go to, {[slot] = item, false: empty}, best first, the
-- judged piece x aside; nil: none owned, so the worn ones stay. The hands are the best loadout (GearRank.Hands).
local function heldFor(st, loc, slots, x)
  local R, out = DR.GearRank, {}
  if HANDS[loc] then
    if not (st.off[16] or st.off[17]) then return nil end
    local list, two = {}, nil
    for _, c in ipairs(st.all) do
      if HANDS[c.loc] and c ~= x and not c.offSpec and c.item then
        list[#list + 1] = c
        if c.loc == TWO and (not two or c.score > two.score) then two = c end
      end
    end
    if not two then list[#list + 1] = { loc = TWO, score = -math.huge } end -- (so a pair alone is a loadout too)
    local lo = R.Hands(list, st.dual, true)
    if lo and not lo.twoWins then
      out[16], out[17] = inSlot(lo.main, 16), lo.off and inSlot(lo.off, 17) or nil
    elseif two then
      out[16], out[17] = inSlot(two, 16), false
    end
    return next(out) and out or nil
  end
  local free, group = {}, R.GroupOf(loc)
  for _, c in ipairs(st.all) do
    if c.where ~= "worn" and c ~= x and c.item and R.GroupOf(c.loc) == group then free[#free + 1] = c end
  end
  table.sort(free, function(a, b) if a.score ~= b.score then return a.score > b.score end return tostring(a.key) < tostring(b.key) end)
  local n = 0
  for _, slot in ipairs(slots or {}) do
    if st.off[slot] and free[n + 1] then n = n + 1; out[slot] = inSlot(free[n], slot) end
  end
  return next(out) and out or nil
end

local function isSpec(row, key)
  local k = row and row.spec and row.spec.key
  return k ~= nil and (k == key or (k == "Bear" and key == "Feral") or (k == "Feral" and key == "Bear"))
end

-- The verdict v of a piece with its main-spec row measured against the main spec's own pieces; v itself when nothing
-- changes. judge(specs, held): Advise's judgement for these specs, `held` in place of what is worn. st: Off.state.
function Off.Verdict(v, st, item, loc, slots, specs, judge)
  if not (st and type(v) == "table" and not v.stub and v.rows) then return v end
  local at
  for i, row in ipairs(v.rows) do if isSpec(row, st.spec.key) then at = i end end
  local held = at and heldFor(st, loc, slots, find(st, item))
  if not held then return v end
  local spec = st.spec
  for _, s in ipairs(specs or {}) do if isSpec({ spec = s }, st.spec.key) then spec = s end end
  local n = judge({ spec }, held)
  local new = n and not n.stub and n.rows and n.rows[1]
  if not new or new.stub then return v end
  local function swapped(rows, row)
    local list = {}
    for i, r in ipairs(rows) do list[i] = i == at and row or r end
    return list
  end
  local out = DR.GearAdvise.Sum(swapped(v.rows, new))
  out.into, out.based = v.into, new.spec.key
  for i, e in ipairs(v.each or {}) do -- (the answer per ring slot)
    local own = n.each and n.each[i] and n.each[i].rows[1] or new
    out.each = out.each or {}
    out.each[i] = { into = e.into, rows = swapped(e.rows, own) }
  end
  return out
end

-- A set saved, changed or deleted: the bags are read again
if DR.On then
  DR:On("EQUIPMENT_SETS_CHANGED", function() if DR.Live then DR.Live.gearDirty = true end end)
end
