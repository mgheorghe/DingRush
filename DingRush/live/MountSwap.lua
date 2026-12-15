-- Mount-speed trinket swap (#776): while riding, the best mount-speed trinket (Carrot on a Stick) takes the weaker
-- combat trinket's slot; on dismount, or when the fight ends, the trinket that came off goes back.
local _, DR = ...

local MS = { KNOWN = { [11122] = 3 } } -- id -> mount speed %, when the item's text doesn't say
DR.MountSwap = MS

local type, tonumber, tostring, pcall, ipairs, format, max, min = type, tonumber, tostring, pcall, ipairs, string.format,
  math.max, math.min
local SLOTS = { 13, 14 }

local function flag(f) return DR.U.flag(f) end
local function inCombat() return (InCombatLockdown and InCombatLockdown()) or flag(UnitAffectingCombat) end
local function idOf(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end
local function lines(kind, a, b, link)
  local f = DR.Live and DR.Live.TipLines
  local ok, t = pcall(f, kind, a, b, link)
  return ok and type(t) == "table" and t or {}
end
local function isTrinket(id)
  local _, _, loc = DR.Live._.itemInstant(id)
  return loc == "INVTYPE_TRINKET"
end
local function state() return type(DingRushLog) == "table" and DingRushLog.mountSwap or nil end
local function setState(s) if type(DingRushLog) == "table" then DingRushLog.mountSwap = s end end

function MS.On()
  local GS = DR.GearSettings
  return not GS or GS.Get("mountSwap") ~= false
end

-- The mount speed % an item adds (0: none): its "mount speed by N%" line, its spell's name, else the known list.
function MS.Speed(id, tl)
  for _, l in ipairs(tl or {}) do
    local pct = tostring(l.left or ""):lower():match("mount speed by (%d+)%%")
    if pct then return tonumber(pct) end
  end
  local f = (C_Item and C_Item.GetItemSpell) or GetItemSpell
  if f and id then
    local ok, name = pcall(f, id)
    if ok and type(name) == "string" and name:lower():find("mount speed", 1, true) then return MS.KNOWN[id] or 1 end
  end
  return id and MS.KNOWN[id] or 0
end

-- each bag slot: fn(bag, slot, info)
local function eachBag(fn)
  local L = DR.Live._
  for bag = 0, 4 do
    for slot = 1, L.numSlots(bag) do
      local info = L.bagInfo(bag, slot)
      if info and fn(bag, slot, info) then return end
    end
  end
end

local function bestInBags()
  local best, pct = nil, 0
  eachBag(function(bag, slot, info)
    if isTrinket(info.itemID) then
      local p = MS.Speed(info.itemID, lines("bag", bag, slot, info.hyperlink))
      if p > pct then best, pct = info, p end
    end
  end)
  return best, pct
end

local function findInBags(id)
  local link
  eachBag(function(_, _, info)
    if info.itemID == id then link = info.hyperlink or id return true end
  end)
  return link
end

-- The worn trinket to take off: the weaker by the advisor's score; when the two are close, a passive one before a
-- Use one on cooldown before a ready Use one (equipping starts a 30 s cooldown). nil link: an empty slot.
function MS.PickSlot()
  local L, c = DR.Live, {}
  for i, slot in ipairs(SLOTS) do
    local link = GetInventoryItemLink("player", slot)
    if not link then return { slot = slot } end
    local tl = lines("inv", "player", slot, link)
    local use = false
    for _, l in ipairs(tl) do
      if tostring(l.left or ""):find("Use:", 1, true) then use = true break end
    end
    local ready = false
    if use and GetInventoryItemCooldown then
      local ok, start, dur = pcall(GetInventoryItemCooldown, "player", slot)
      ready = ok and (not dur or dur == 0 or (start or 0) + dur <= (GetTime and GetTime() or 0))
    end
    local okS, sc = pcall(function() return L:GearScore(link) + L:ProcScore(link, tl) end)
    c[i] = { slot = slot, link = link, score = okS and sc or 0, kind = use and (ready and 2 or 1) or 0 }
  end
  local a, b = c[1], c[2]
  local hi, lo = max(a.score, b.score), min(a.score, b.score)
  local GS = DR.GearSettings
  if (hi <= 0 or hi <= lo * (GS and GS.Margin() or 1.10)) and a.kind ~= b.kind then
    return a.kind < b.kind and a or b
  end
  return b.score < a.score and b or a
end

local function equip(link, slot)
  if InCombatLockdown and InCombatLockdown() then return false end
  local f = (C_Item and C_Item.EquipItemByName) or EquipItemByName
  return f and (pcall(f, link, slot)) or false
end

local function swapIn()
  local item, pct = bestInBags()
  if not item then return end
  for _, slot in ipairs(SLOTS) do
    local l = GetInventoryItemLink("player", slot)
    if l and MS.Speed(idOf(l), lines("inv", "player", slot, l)) >= pct then return end -- one as fast is worn
  end
  local out = MS.PickSlot()
  if equip(item.hyperlink or item.itemID, out.slot) and out.link then
    setState({ slot = out.slot, id = idOf(out.link), link = out.link, carrot = item.itemID })
  end
end

function MS.Back(s, waited)
  setState(nil)
  MS.waited = nil
  if idOf(GetInventoryItemLink("player", s.slot)) ~= s.carrot then return end -- changed by hand: left alone
  local link = findInBags(s.id)
  if not link then
    DR.Print(format("%s is no longer in your bags: the mount trinket stays on.", tostring(s.link or "The trinket")))
  elseif equip(link, s.slot) and waited then
    DR.Print(format("%s is back on: the swap waited for the fight to end.", tostring(s.link)))
  end
end

-- Every event lands here: mounted swaps in, not mounted swaps back; combat, death and a taxi wait.
function MS.Check()
  local mounted = flag(IsMounted)
  MS.mounted = mounted
  local s = state()
  if inCombat() then
    if s and not mounted then MS.waited = true end
    return
  end
  if flag(UnitIsDeadOrGhost) then return end
  if mounted then
    if not s and MS.On() and not flag(UnitOnTaxi) then swapIn() end
  elseif s then
    MS.Back(s, MS.waited)
  end
end

local KEEP_OUT = "swapped out for the ride: it goes back on when you dismount"
local KEEP_MOUNT = "mount-speed trinket: worn while riding"
-- Gear scan (Live.ScanGear): the mount trinkets and the trinket swapped out are kept, never sold or offered.
function MS.Guard(L, eval, pieces)
  local s = state()
  local GR = DR.GearReview
  for _, p in ipairs(pieces or {}) do
    if p.equipLoc == "INVTYPE_TRINKET" then
      local out = s and p.id == s.id
      if out or MS.Speed(p.id, p.lines) > 0 then
        eval[p.key] = { upgrade = false, unsure = true, mountSwap = out and KEEP_OUT or KEEP_MOUNT }
        local r = out and GR and GR.res and GR.res[p.key]
        if r then r.surplus = nil end
        local o = L.gearOffer
        if o and o.bag == p.bag and o.slot == p.slot then L.gearOffer = nil end
      end
    end
  end
  -- the mount trinket's slot reads as a weak trinket while swapped: no trinket "Equip" offer then
  local o = L.gearOffer
  if s and o and isTrinket(idOf(o.link)) then L.gearOffer = nil end
end

function MS.Command(rest)
  local v = ({ on = true, off = false })[tostring(rest or ""):lower():match("^%s*(%S*)")]
  if v == nil then v = not MS.On() end
  local GS = DR.GearSettings
  if GS then GS.Set("mountSwap", v) end
  DR.Print("mount-speed trinket swap " .. (MS.On() and "on" or "off"))
end

for _, ev in ipairs({ "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_REGEN_ENABLED", "PLAYER_ALIVE", "PLAYER_UNGHOST",
  "PLAYER_ENTERING_WORLD", "PLAYER_CONTROL_GAINED" }) do
  DR:On(ev, function() MS.Check() end)
end
-- clients without the mount event: the player's aura change, one flag read unless the mount state flips
DR:On("UNIT_AURA", function(_, unit)
  if unit == "player" and flag(IsMounted) ~= MS.mounted then MS.Check() end
end)
DR.commands = DR.commands or {}
DR.commands.mountswap = MS.Command
