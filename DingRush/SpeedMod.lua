-- DingRush movement speed modifiers (#611): DR.SpeedMod.Factor(who, level, ctx), the multiplier on the one run speed.
-- Read by TravelNet's foot legs and the router's COST.Travel. Learn levels are hand-entered Classic trainer levels.
local _, DR = ...
local SM = {}
DR.SpeedMod = SM

-- K: the factor and the learn level of each ability, and a shift's cast time (s).
local K = { GHOST_WOLF = 1.4, GHOST_WOLF_LVL = 20, GHOST_WOLF_CAST = 3, CHEETAH = 1.3, CHEETAH_LVL = 20,
  PACK = 1.3, PACK_LVL = 40, TRAVEL_FORM = 1.4, TRAVEL_FORM_LVL = 30, CAT_FORM_LVL = 20, FELINE_SWIFTNESS = 1.15 }
SM.K = K

-- Each entry: name, class, race, spec (the leading tree), level, factor, cast (s), outdoors, combat (false: out of
-- combat only), daze (a hit cancels it). Paladin (mounted aura) and racials: none in Classic.
local function entries()
  return {
    { name = "Ghost Wolf", class = "SHAMAN", level = K.GHOST_WOLF_LVL, factor = K.GHOST_WOLF, cast = K.GHOST_WOLF_CAST,
      outdoors = false, combat = true },
    { name = "Aspect of the Cheetah", class = "HUNTER", level = K.CHEETAH_LVL, factor = K.CHEETAH, cast = 0,
      outdoors = false, combat = true, daze = true },
    { name = "Aspect of the Pack", class = "HUNTER", level = K.PACK_LVL, factor = K.PACK, cast = 0, outdoors = false,
      combat = true, daze = true },
    { name = "Travel Form", class = "DRUID", level = K.TRAVEL_FORM_LVL, factor = K.TRAVEL_FORM, cast = 0, outdoors = true,
      combat = false },
    -- Feline Swiftness (a Feral talent, rank 1) in Cat Form: the talent is read as the Feral lead (no talent query here)
    { name = "Cat Form (Feline Swiftness)", class = "DRUID", spec = "Feral", level = K.CAT_FORM_LVL,
      factor = K.FELINE_SWIFTNESS, cast = 0, outdoors = false, combat = true },
  }
end
SM.Entries = entries()
local function norm(s) return s and (string.upper(tostring(s)):gsub("%s", "")) or nil end

-- the best factor that applies to who ({ class, race, spec, talents }) at level under ctx ({ mounted, indoors, combat,
-- hit, sec }); 1 when none. A mount is its own speed: nothing stacks with it. ctx.sec, the leg's seconds on foot at the
-- base speed, makes a cast count: a shift that costs more than it saves is skipped.
function SM.Factor(who, level, ctx)
  ctx = ctx or {}
  if ctx.mounted or type(who) ~= "table" then return 1 end
  local cls, race, spec = norm(who.class), norm(who.race), norm(who.spec)
  local best = 1
  for _, e in ipairs(SM.Entries) do
    local f = e.factor
    local okWho = e.class == cls and (not e.race or norm(e.race) == race)
      and (not e.spec or norm(e.spec) == spec or (who.talents and who.talents[e.name]))
    if okWho and (tonumber(level) or 0) >= e.level and f > 1
      and not (e.outdoors and ctx.indoors) and not (e.combat == false and ctx.combat)
      and not (e.daze and ctx.hit) then
      if e.cast > 0 and ctx.sec then f = ctx.sec / (e.cast + ctx.sec / f) end
      if f > best then best = f end
    end
  end
  return best
end

-- the playing character as who: class and race from the client, the spec its leading talent tree
SM.AQUATIC_SPELL = 1066 -- Aquatic Form

function SM.Who()
  local cls, race, spec
  if UnitClass then local _, c = UnitClass("player"); cls = c end
  if UnitRace then local _, r = UnitRace("player"); race = r end
  local R = DR.RoleWait
  if R and R.Talents then
    local ok, t = pcall(R.Talents)
    if ok and type(t) == "table" then spec = t[1] end
  end
  local who = { class = cls, race = race, spec = spec }
  -- Aquatic Form comes from a class quest at its level, not the level alone: the live druid says if it has it
  if cls == "DRUID" and DR.SpellKnown then who.aquatic = DR.SpellKnown(SM.AQUATIC_SPELL) and true or false end
  return who
end

-- the playing character's factor on foot now (ctx as Factor's: none means out of combat, outdoors)
local ownF, ownT, ownL, ownC
-- #635: in a live plan (Replan.InPlan) the factor is read once and kept on the plan: it prices thousands of legs
function SM.Own(ctx)
  local R = ctx == nil and DR.Replan
  local p = R and R.InPlan and R.InPlan()
  if p then
    local f = p.footF
    if f == nil then f = SM.Factor(SM.Who(), UnitLevel and UnitLevel("player") or 1); p.footF = f end
    return f
  end
  local level = UnitLevel and UnitLevel("player") or 1
  if ctx then return SM.Factor(SM.Who(), level, ctx) end
  -- outside a plan: kept for one frame (GetTime's frame time) at one level and class
  local now, c = GetTime and GetTime(), UnitClass and select(2, UnitClass("player"))
  if ownF and now and now == ownT and level == ownL and c == ownC then return ownF end
  ownF, ownT, ownL, ownC = SM.Factor(SM.Who(), level), now, level, c
  return ownF
end
