-- Trinket swaps into the weaker trinket's slot: the mount-speed one (Carrot on a Stick) while riding (#776, #820), the
-- Argent Dawn Commission in the Plaguelands, Scholomance and Stratholme, for Scourgestones (#1048).
-- Both share one saved snapshot of the real trinkets: it goes back when neither is wanted.
local _, DR = ...

local MS = { KNOWN = { [11122] = 3 } } -- id -> mount speed %, when the item's text doesn't say
MS.K = { retrySec = 1, retries = 5 }
MS.NOSTACK = { [26022] = "Pursuit of Justice", [26023] = "Pursuit of Justice" } -- spell id -> name
-- #1048: the trinkets with the Argent Dawn Commission effect, and the places whose mobs drop Scourgestones for it
MS.DAWN = { [12846] = true, [13209] = true, [19812] = true }
MS.DAWN_MAPS = { [1422] = true, [1423] = true }
MS.DAWN_INST = { [289] = true, [329] = true }
DR.MountSwap = MS

local type, tonumber, tostring, pcall, ipairs, pairs, format, max, min = type, tonumber, tostring, pcall, ipairs, pairs,
  string.format, math.max, math.min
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
-- The player changed the trinkets by hand: the state goes, and the Commission stays off until the next place (#1048).
local function byHand()
  setState(nil)
  if type(DingRushLog) == "table" then DingRushLog.dawnHand = MS.place or nil end
end
-- The saved swap: snap (real trinkets by slot), carrot (the item put on; kind "dawn": the Commission), slot/id/link
-- (where it sits, what it replaced), seen (read as worn), prev (the swap item it takes over from, until seen).
-- A pre-#820 save (no snap) is read as one when the carrot is where it says.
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

function MS.DawnOn(place)
  local GS = DR.GearSettings
  return not GS or GS.Get(tostring(place):find("^i") and "dawnDungeon" or "dawnSwap") ~= false
end

-- Where the Commission counts: "m<map>" or "i<instance>"; nil elsewhere, false when the game doesn't say yet.
function MS.Place()
  if IsInInstance and DR.Plain(IsInInstance()) then
    local ok, _, _, _, _, _, _, _, id = pcall(GetInstanceInfo)
    id = ok and tonumber(DR.Plain(id)) or nil
    if not id then return false end
    return MS.DAWN_INST[id] and "i" .. id or nil
  end
  local map = C_Map and C_Map.GetBestMapForUnit and tonumber(DR.Plain(C_Map.GetBestMapForUnit("player")))
  if not map then return false end
  return MS.DAWN_MAPS[map] and "m" .. map or nil
end

local function known(id)
  for _, f in ipairs({ IsPlayerSpell or false, IsSpellKnown or false }) do
    if f then
      local ok, v = pcall(f, id)
      if ok and v then return true end
    end
  end
  return false
end
-- the talent by spell or name, for a client whose spell API doesn't list talent passives
local function talented(names)
  local T = DR.Talents
  for _, t in ipairs(T.Read(T.Group())) do
    if MS.NOSTACK[t.spell or 0] then return MS.NOSTACK[t.spell] end
    if t.name and names[t.name] then return t.name end
  end
end

-- The name of a known skill whose mount speed doesn't stack with the carrot, else nil.
function MS.Blocker()
  local names = {}
  for id, name in pairs(MS.NOSTACK) do
    if known(id) then return name end
    names[name] = true
  end
  return talented(names)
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

local function dawnInBags()
  local best, at
  eachBag(function(bag, slot, info)
    if MS.DAWN[info.itemID] then best, at = info, { bag, slot } return true end
  end)
  return best, at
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

-- The state follows what is worn: slot/id/link name the snapshot trinket the swap item replaced. A new trinket in the
-- other slot joins the snapshot; any other hand change drops the state: false then.
local function sync(s)
  local at, same, other = nil, true, nil
  for _, slot in ipairs(SLOTS) do
    local id, sn = wornId(slot), s.snap[slot]
    if id ~= (sn and sn.id or nil) then same = false end
    if id and id == s.carrot then at, s.seen, s.prev = slot, true, nil
    elseif id and id == s.prev then at = at or slot
    elseif id and id ~= (s.snap[13] and s.snap[13].id) and id ~= (s.snap[14] and s.snap[14].id) then other = slot end
  end
  if other then
    if not at then byHand() return false end
    s.snap[other] = { id = wornId(other), link = GetInventoryItemLink("player", other) }
  elseif not at and not same then byHand() return false end
  local sn = at and s.snap[at]
  if sn then s.slot, s.id, s.link = at, sn.id, sn.link end
  return true, same, at ~= nil
end

local function retry()
  if MS.timer or (MS.tries or 0) >= MS.K.retries or not (C_Timer and C_Timer.After) then return end
  MS.tries, MS.timer = (MS.tries or 0) + 1, true
  C_Timer.After(MS.K.retrySec, function() MS.timer = nil MS.Check() end)
end

-- Puts a swap item on: with a state in the slot that is already given up, else in the weaker one (snapshot first).
-- Not worn after it (refused, a locked item, the server's answer still to come): tried again.
local function swapIn(item, at, kind)
  if canCursor() and cursorBusy() then return retry() end
  local s, id = state(), item.itemID
  if s then
    if not sync(s) then return end
    if id ~= s.carrot then s.prev, s.carrot, s.seen = s.carrot, id, nil end
    s.kind = kind
  else
    local out = MS.PickSlot()
    if not out.link then place(at, out.slot, item.hyperlink or id) return end -- an empty slot: nothing to restore
    local snap = {}
    for _, slot in ipairs(SLOTS) do
      local l = GetInventoryItemLink("player", slot)
      snap[slot] = l and { id = idOf(l), link = l } or false
    end
    s = { slot = out.slot, id = idOf(out.link), link = out.link, carrot = id, kind = kind, snap = snap }
    setState(s)
  end
  MS.waited = nil
  place(at, s.slot, item.hyperlink or id)
  if sync(s) and not s.seen then retry() end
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
          local dawn = s.kind == "dawn"
          setState(nil)
          DR.Print(format("%s is no longer in your bags: the %s stays on.", tostring(sn.link or "The trinket"),
            dawn and "Argent Dawn trinket" or "mount trinket"))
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

-- once per session: the carrot stays off for the skill
local function tellBlocked(link, b)
  if MS.told then return end
  MS.told = true
  DR.Print(format("%s stays off: %s already speeds your mount and they don't stack.", tostring(link), b))
end

-- Riding: true when it settles what is worn (the carrot goes or is on); false: nothing to put on for the ride.
local function ride(s)
  local on = s and s.kind ~= "dawn"
  if not (on or MS.On()) then return false end
  local b = MS.Blocker()
  if on and not b then
    local live, _, worn = sync(s)
    if not live or worn or s.seen then return true end
  end
  if b and on then
    tellBlocked(GetInventoryItemLink("player", s.slot) or "Carrot on a Stick", b)
    return false
  end
  local item, pct, at = bestInBags()
  if b then
    if item then tellBlocked(item.hyperlink or "Carrot on a Stick", b) end
    return false
  end
  for _, slot in ipairs(SLOTS) do
    local l = GetInventoryItemLink("player", slot)
    local p = l and MS.Speed(idOf(l), lines("inv", "player", slot, l)) or 0
    if p > 0 and p >= pct then return true end -- one as fast is worn
  end
  if not item then return on or false end
  swapIn(item, at)
  return true
end

-- In a Scourgestone place (#1048): true when the Commission goes or is on, or the player took it off by hand.
local function dawn(s, here)
  if not here or not MS.DawnOn(here) or DingRushLog.dawnHand == here or not canCursor() then return false end
  if s and s.kind == "dawn" then
    local live, _, worn = sync(s)
    if not live or worn then return true end
    if s.seen then byHand() return true end -- the old trinket put back by hand
  elseif s then
    for _, slot in ipairs(SLOTS) do
      if s.snap[slot] and MS.DAWN[s.snap[slot].id] then return false end -- the snapshot has the effect
    end
  else
    for _, slot in ipairs(SLOTS) do
      local id = wornId(slot)
      if id and MS.DAWN[id] then return true end
      if not id and GetInventoryItemID and GetInventoryItemID("player", slot) then retry() return true end -- not read yet
    end
  end
  local item, at = dawnInBags()
  if not item then return false end
  swapIn(item, at, "dawn")
  return true
end

-- Every event lands here: riding wants the carrot, a Scourgestone place the Commission, else the snapshot goes back;
-- combat, death and a taxi wait.
function MS.Check()
  local mounted = flag(IsMounted)
  MS.mounted = mounted
  local s = state()
  if inCombat() then
    if s and not mounted and s.kind ~= "dawn" then MS.waited = true end
    return
  end
  if flag(UnitIsDeadOrGhost) or flag(UnitOnTaxi) then return end
  local here = MS.Place()
  if here == false then
    retry()
    if s and s.kind == "dawn" then return end
  elseif type(DingRushLog) == "table" then
    MS.place = here
    if DingRushLog.dawnHand ~= here then DingRushLog.dawnHand = nil end
  end
  if mounted and ride(s) then return end
  if dawn(s, here) then return end
  if s then MS.Back(s, MS.waited) end
end

local KEEP_OUT = "swapped out for the ride: it goes back on when you dismount"
local KEEP_OUT_DAWN = "swapped out for the Argent Dawn trinket: it goes back on when you leave"
local KEEP_DAWN = "worn in the Plaguelands, Scholomance and Stratholme: Scourgestones drop only with it on"
local KEEP_MOUNT = "mount-speed trinket: worn while riding"
local KEEP_BLOCKED = "mount-speed trinket: not worn, %s already speeds your mount (they don't stack)"
local function snapped(s, id)
  return s and id and (id == s.id or (s.snap[13] and s.snap[13].id == id) or (s.snap[14] and s.snap[14].id == id))
end
-- Gear scan (Live.ScanGear): the mount and Argent Dawn trinkets and the trinket swapped out are kept, never sold or offered.
function MS.Guard(L, eval, pieces)
  local s = state()
  local GR = DR.GearReview
  local b = MS.Blocker()
  for _, p in ipairs(pieces or {}) do
    if p.equipLoc == "INVTYPE_TRINKET" then
      local out, dawnItem = snapped(s, p.id) and p.id ~= s.carrot, MS.DAWN[p.id]
      if out or dawnItem or MS.Speed(p.id, p.lines) > 0 then
        eval[p.key] = { upgrade = false, unsure = true, mountSwap = dawnItem and KEEP_DAWN
          or out and (s.kind == "dawn" and KEEP_OUT_DAWN or KEEP_OUT) or (b and format(KEEP_BLOCKED, b) or KEEP_MOUNT) }
        local r = (out or dawnItem) and GR and GR.res and GR.res[p.key]
        if r then r.surplus = nil end
        local o = L.gearOffer
        if o and o.bag == p.bag and o.slot == p.slot then L.gearOffer = nil end
      end
    end
  end
  -- the swap item's slot reads as a weak trinket while swapped: no trinket "Equip" offer then
  local o = L.gearOffer
  if s and o and isTrinket(idOf(o.link)) then L.gearOffer = nil end
end

local function command(key, label, rest)
  local GS = DR.GearSettings
  if not GS then return end
  local v = ({ on = true, off = false })[tostring(rest or ""):lower():match("^%s*(%S*)")]
  if v == nil then v = GS.Get(key) == false end
  GS.Set(key, v)
  DR.Print(label .. (GS.Get(key) ~= false and " on" or " off"))
  MS.Check()
end
function MS.Command(rest) command("mountSwap", "mount-speed trinket swap", rest) end
-- /dr dawnswap on|off, /dr dawnswap dungeons on|off
function MS.DawnCommand(rest)
  if type(DingRushLog) == "table" then DingRushLog.dawnHand = nil end -- asked for: also after a change by hand
  local d, r = tostring(rest or ""):lower():match("^%s*(dungeons?)%s*(.*)$")
  if d then command("dawnDungeon", "Argent Dawn trinket swap in Scholomance and Stratholme", r)
  else command("dawnSwap", "Argent Dawn trinket swap in the Plaguelands", rest) end
end

for _, ev in ipairs({ "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_REGEN_ENABLED", "PLAYER_ALIVE", "PLAYER_UNGHOST",
  "PLAYER_ENTERING_WORLD", "PLAYER_CONTROL_GAINED", "ZONE_CHANGED_NEW_AREA" }) do
  DR:On(ev, function()
    if ev ~= "PLAYER_MOUNT_DISPLAY_CHANGED" then MS.tries = 0 end
    MS.Check()
    -- the map can still be the old zone's at this event: one more look
    if ev == "ZONE_CHANGED_NEW_AREA" and C_Timer and C_Timer.After then C_Timer.After(MS.K.retrySec, MS.Check) end
  end)
end
-- busy events: only while a swap is saved (no bag scan per bag update)
for _, ev in ipairs({ "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_DISABLED" }) do
  DR:On(ev, function() if state() then MS.Check() end end)
end
-- a respec or a new rank: only while riding or a swap is saved
for _, ev in ipairs({ "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE", "ACTIVE_TALENT_GROUP_CHANGED", "SPELLS_CHANGED" }) do
  DR:On(ev, function() if MS.mounted or state() then MS.Check() end end)
end
-- clients without the mount event: the player's aura change, one flag read unless the mount state flips
DR:On("UNIT_AURA", function(_, unit)
  if unit == "player" and flag(IsMounted) ~= MS.mounted then MS.Check() end
end)
DR.commands = DR.commands or {}
DR.commands.mountswap = MS.Command
DR.commands.dawnswap = MS.DawnCommand
