-- Mount-speed trinket swap (#776, #820): while riding, the best mount-speed trinket (Carrot on a Stick) takes the
-- weaker combat trinket's slot; on dismount, or when the fight ends, both trinket slots go back to the snapshot.
local _, DR = ...

local MS = { KNOWN = { [11122] = 3 } } -- id -> mount speed %, when the item's text doesn't say
MS.K = { retrySec = 1, retries = 5 }
DR.MountSwap = MS

local type, tonumber, tostring, pcall, ipairs, format, max, min = type, tonumber, tostring, pcall, ipairs, string.format,
  math.max, math.min
local SLOTS = { 13, 14 }
local OTHER = { [13] = 14, [14] = 13 }

local function flag(f) return DR.U.flag(f) end
local function inCombat() return (InCombatLockdown and InCombatLockdown()) or flag(UnitAffectingCombat) end
local function idOf(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end
local function wornId(slot) return idOf(GetInventoryItemLink("player", slot)) end
local function lines(kind, a, b, link)
  local f = DR.Live and DR.Live.TipLines
  local ok, t = pcall(f, kind, a, b, link)
  return ok and type(t) == "table" and t or {}
end
local function isTrinket(id)
  local _, _, loc = DR.Live._.itemInstant(id)
  return loc == "INVTYPE_TRINKET"
end
local function setState(s)
  if type(DingRushLog) == "table" then DingRushLog.mountSwap = s end
  MS.tries, MS.waited = 0, nil
end
-- the saved swap; a pre-#820 save (one slot, no snapshot) is read as a snapshot when the carrot is where it says
local function state()
  local s = type(DingRushLog) == "table" and DingRushLog.mountSwap or nil
  if type(s) ~= "table" then return nil end
  if type(s.snap) ~= "table" then
    local o = OTHER[s.slot]
    local l = o and GetInventoryItemLink("player", o)
    if not o or wornId(s.slot) ~= s.carrot or idOf(l) == s.carrot then setState(nil) return nil end
    s.snap = { [s.slot] = { id = s.id, link = s.link }, [o] = l and { id = idOf(l), link = l } or false }
  end
  return s
end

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
  local best, pct, at = nil, 0, nil
  eachBag(function(bag, slot, info)
    if isTrinket(info.itemID) then
      local p = MS.Speed(info.itemID, lines("bag", bag, slot, info.hyperlink))
      if p > pct then best, pct, at = info, p, { bag, slot } end
    end
  end)
  return best, pct, at
end

-- the item's bag and slot, and its link
local function findInBags(id)
  local at, link
  eachBag(function(bag, slot, info)
    if info.itemID == id then at, link = { bag, slot }, info.hyperlink or id return true end
  end)
  return at, link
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

local function cursorBusy()
  if CursorHasItem then return CursorHasItem() and true or false end
  local ok, v = pcall(GetCursorInfo)
  return ok and v ~= nil
end
local function pickBag() return (C_Container and C_Container.PickupContainerItem) or PickupContainerItem end
local function canCursor() return pickBag() and PickupInventoryItem and (CursorHasItem or GetCursorInfo) and true end

-- Puts an item into the slot with the cursor, so the slot is exact: from a bag ({ bag, slot }) or the other
-- trinket slot (a number). The cursor must be empty before; anything left on it is put back. Without the cursor API:
-- EquipItemByName (its slot is not always honoured).
local function place(from, slot, link)
  if inCombat() then return false end
  if not canCursor() then
    local f = (C_Item and C_Item.EquipItemByName) or EquipItemByName
    return f and (pcall(f, link, slot)) or false
  end
  if cursorBusy() then return false end
  local ok
  if type(from) == "table" then ok = pcall(pickBag(), from[1], from[2]) else ok = pcall(PickupInventoryItem, from) end
  if ok and cursorBusy() then ok = pcall(PickupInventoryItem, slot) else ok = false end
  if cursorBusy() then
    if ClearCursor then pcall(ClearCursor) end
    return false
  end
  return ok
end

local function swapIn()
  if canCursor() and cursorBusy() then return end
  local item, pct, at = bestInBags()
  if not item then return end
  for _, slot in ipairs(SLOTS) do
    local l = GetInventoryItemLink("player", slot)
    if l and MS.Speed(idOf(l), lines("inv", "player", slot, l)) >= pct then return end -- one as fast is worn
  end
  local out = MS.PickSlot()
  if not out.link then place(at, out.slot, item.hyperlink or item.itemID) return end -- an empty slot: nothing to restore
  local snap = {}
  for _, slot in ipairs(SLOTS) do
    local l = GetInventoryItemLink("player", slot)
    snap[slot] = l and { id = idOf(l), link = l } or false
  end
  setState({ slot = out.slot, id = idOf(out.link), link = out.link, carrot = item.itemID, snap = snap })
  place(at, out.slot, item.hyperlink or item.itemID)
end

-- The state follows what is worn: slot/id/link name the snapshot trinket the carrot replaced. A hand change (the
-- carrot off with the slots not the snapshot, or a trinket that is neither) drops it; false then.
local function sync(s)
  local carrotAt, same = nil, true
  for _, slot in ipairs(SLOTS) do
    local id, sn = wornId(slot), s.snap[slot]
    if id ~= (sn and sn.id or nil) then same = false end
    if id == s.carrot then carrotAt = slot
    elseif id and id ~= (s.snap[13] and s.snap[13].id) and id ~= (s.snap[14] and s.snap[14].id) then
      setState(nil) return false
    end
  end
  if not carrotAt and not same then setState(nil) return false end
  local sn = carrotAt and s.snap[carrotAt]
  if sn then s.slot, s.id, s.link = carrotAt, sn.id, sn.link end
  return true, same
end

local function retry()
  if MS.timer or (MS.tries or 0) >= MS.K.retries or not (C_Timer and C_Timer.After) then return end
  MS.tries, MS.timer = (MS.tries or 0) + 1, true
  C_Timer.After(MS.K.retrySec, function() MS.timer = nil MS.Check() end)
end

-- Both slots back to the snapshot: a slot's item from the bags, or from the other slot. The state stays until the
-- two slots read equal to it; a trinket gone from the bags is said once.
function MS.Back(s, waited)
  for _ = 1, 3 do -- at most two moves, then the check
    local live, same = sync(s)
    if not live then return end
    if same then
      setState(nil)
      if waited then DR.Print(format("%s is back on: the swap waited for the fight to end.", tostring(s.link))) end
      return
    end
    local moved = false
    for _, slot in ipairs(SLOTS) do
      local sn = s.snap[slot]
      if sn and wornId(slot) ~= sn.id then
        local from, link = nil, sn.link
        if wornId(OTHER[slot]) == sn.id then from = OTHER[slot] else from, link = findInBags(sn.id) end
        if not from then
          setState(nil)
          DR.Print(format("%s is no longer in your bags: the mount trinket stays on.", tostring(sn.link or "The trinket")))
          return
        end
        moved = place(from, slot, link or sn.link)
        break
      end
    end
    if not moved then break end
  end
  retry()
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
  if flag(UnitIsDeadOrGhost) or flag(UnitOnTaxi) then return end
  if mounted then
    if s then sync(s) elseif MS.On() then swapIn() end
  elseif s then
    MS.Back(s, MS.waited)
  end
end

local KEEP_OUT = "swapped out for the ride: it goes back on when you dismount"
local KEEP_MOUNT = "mount-speed trinket: worn while riding"
local function snapped(s, id)
  return s and id and (id == s.id or (s.snap[13] and s.snap[13].id == id) or (s.snap[14] and s.snap[14].id == id))
end
-- Gear scan (Live.ScanGear): the mount trinkets and the trinket swapped out are kept, never sold or offered.
function MS.Guard(L, eval, pieces)
  local s = state()
  local GR = DR.GearReview
  for _, p in ipairs(pieces or {}) do
    if p.equipLoc == "INVTYPE_TRINKET" then
      local out = snapped(s, p.id) and p.id ~= s.carrot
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
  DR:On(ev, function()
    if ev == "PLAYER_REGEN_ENABLED" then MS.tries = 0 end
    MS.Check()
  end)
end
-- busy events: only while a swap is saved (no bag scan per bag update)
for _, ev in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_DISABLED" }) do
  DR:On(ev, function() if state() then MS.Check() end end)
end
-- clients without the mount event: the player's aura change, one flag read unless the mount state flips
DR:On("UNIT_AURA", function(_, unit)
  if unit == "player" and flag(IsMounted) ~= MS.mounted then MS.Check() end
end)
DR.commands = DR.commands or {}
DR.commands.mountswap = MS.Command
