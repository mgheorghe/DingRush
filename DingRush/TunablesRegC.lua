-- DingRush: the tunables registry's fourth part (#261, #797): the per-spec table's and Fishing's; same doc format as TunablesReg.lua.
local _, DR = ...
local R = DR.Tunables.Register

-- The per-spec table's reference and bounds (#598; SpecTraits.lua)
R("SpecTraits", DR.SpecTraits.K, {
  TAG_REF = "s|the reference spec's time to tag a contested mob: raceCrowd = 1 + (global - 1) x spec tag / this|ESTIMATE",
  SURV_MIN = "x|the least survivability counted: a spec's death risk is read against its class's leveling tree's, both bounded by SURV_MIN and SURV_MAX (#590)|ESTIMATE",
  SURV_MAX = "x|the most survivability counted|ESTIMATE",
  AOE_NONE = "share|a spec with no AoE brings this share of a mage party's AoE kills an hour (the party's share)|ESTIMATE",
  MY_SEC = "s|the player's own risk multiplier is read again after this (a talent change shows within it)|-",
  TANK_LOOP = "share|#797: a tank spec's share of the grind's kill-loop excess: GrindLoop = 1 + (grindLoop - 1) x this|ESTIMATE",
})

-- live/Radar.lua: the named-mob radar (#88) and its sighting's price (#810)
R("Radar", DR.Live.Radar.K, {
  WATCH_EVERY = "s|the watch list is rebuilt this often|-",
  LOOKAHEAD = "steps|route steps ahead whose named mobs are watched|-",
  FEW_SPAWNS = "spawns|a mob with at most this many spawn points is a named target of a one- or two-mob objective|-",
  ALERT_AGAIN = "s|the same spawn alerts again after this long|-",
  NAME_GUARD = "s|the same name alerts again after this long|-",
  FOUND_SEC = "s|a sighting holds NOW this long after it was last seen|-",
  MARKER_SEC = "s|the TomTom marker of a sighting is removed after this long|-",
  CHECK_SEC = "s|a spawn point passed without a sighting counts as checked this long|-",
  CHECK_YD = "yd|a spawn point within this range counts as checked (nameplate range unknown)|-",
  LEAVE_YD = "yd|this far from the sighting you have left it|-",
  ARRIVE_YD = "yd|... and back within this, with no new sighting, it is gone|-",
  MOVE_YD = "yd|seen again this far from its point: the point moves to you|-",
  VIG_EVERY = "s|the vignettes are scanned this often|-",
  SKULL = "index|the raid target the skull button puts on it|-",
  SOUND = "id|the alert's sound kit (RAID_WARNING)|-",
  COMMON_PCT = "%|a common dropper below this QuestieDB rate is no reason to skip the rare's search (#129)|ESTIMATE",
  TRIP_SEC = "s|#810: the route's later visit to a sighted quest mob when it has no step for it|ESTIMATE",
  SKULL_GAP = "levels|#810: a skull (level ??) counts this many levels above you|ESTIMATE",
  DEATH_SEC = "s|#810: a death's seconds when the router's cost model is not loaded|ESTIMATE",
})

-- Profession mode, skinning (live/ProfModeSkin.lua, #822): /dr profession skinning's beast-to-beast loop.
R("ProfModeSkin", DR.ProfModeSkin.K, {
  CELL = "percent|a pack is the beast spawn points on one cell of this size|",
  SKIN_SEC = "s|the skin cast and its loot|ESTIMATE",
  KILL_SEC = "s|a kill when the kill model (Waste.KillSec) can't say|ESTIMATE",
  RESPAWN_SEC = "s|a spawn point you reached stays empty this long; a pack's loop is never shorter|ESTIMATE",
  ARRIVE_YD = "yd|this close to the beast's point it counts as cleared|",
  OVER = "levels|a beast more than this above you is no target|",
  DANGER_SEC = "s|the price of a pack with a camp 3+ above you, per loop|ESTIMATE",
  SWITCH = "x|the pack you are on keeps going until another one's rate beats it by this factor|",
  HOLD_SEC = "s|the beast the arrow points at keeps it against one this much closer|",
  LEVELS_MAX = "levels|levels of a beast's range priced (a wider range is cut from its low end)|",
  CACHE_SEC = "s|a map's beast spawns are listed again after this|",
})
R("ProfModeLeather", DR.ProfModeSkin.LEATHER, {
  light = "level|the least beast level whose skin is Light Leather (Classic skinning guides)|",
  medium = "level|... Medium Leather|",
  heavy = "level|... Heavy Leather|",
  thick = "level|... Thick Leather|",
  rugged = "level|... Rugged Leather|",
})

-- live/HuntGone.lua: hunt spawn points known empty (#825); the rest of LiveObjective is in TunablesReg2.lua
R("LiveObjective", DR.Live.ObjectiveK, {
  HUNT_KILL_YD = "yd|your kill of a hunted mob marks its spawn points this close to you as seen for HUNT_SEEN_SEC|",
  HUNT_TAP_YD = "yd|a dead, tapped or hurt target or mouseover of it in interact range marks its nearest spawn point this close|",
  HUNT_PT_YD = "yd|... and the points this close to that one (the same spawn in another list)|",
  HUNT_GONE_MAX = "marks|such marks kept at most|",
})

-- prof/Fishing.lua
R("Fishing", DR.Fishing.K, {
  NEAR_YD = "yd|this close to known water: Stop here|",
  LEAVE_YD = "yd|walked this far from a spot you were offered without casting: declined|",
  DECLINE_SEC = "s|a declined spot is quiet this long|",
  SPOT_MERGE_YD = "yd|casts this close are one spot|",
  SPOTS_MAX = "count|spots kept|",
  PLAN_EVERY = "s|the fishing plan is worked out this often|",
  PLAN_FLOOR = "s|the plan is kept at least this long before it is worked out again|",
  PLAN_MOVE_YD = "yd|the plan is kept while you stay within this of where it was made|",
  LOOK_STEPS = "steps|route look-ahead: steps|",
  LOOK_SEC = "s|route look-ahead: planned seconds|",
  DETOUR_MAX = "s|a spot farther off the route than this is not near the route|",
  ON_THE_WAY = "s|the town stop's soft limit: on the way|",
  SEC_PER_CAST = "s|cast, bobber, loot; replaced by your own once 30 casts are recorded|ESTIMATE",
  SESSION_GAP = "s|this long without a cast ends a session|",
  SESSION_MOVE_YD = "yd|a move this big ends a session|",
  CATCH_GRACE = "s|after a cast a loot window counts as its catch|",
  CATCH_SPAN = "points|a cast catches (effective skill - no-getaway + this) / this, 0 below the zone's minimum (#843)|cmangos skill - zone + 5 %",
  MOD_SEC = "s|the Fishing skill line's modifier (pole, lure, gear, buffs) is read this often (#843)|",
  ZONE_FADE = "share|past no-getaway a zone skills up this share slower a point|ESTIMATE",
  ZONE_FLOOR = "share|... at least this share|ESTIMATE",
  PRIO_ERRAND = "priority|the fishing errand arrow's priority|",
  PRIO_TIP = "priority|the fishing tip's priority|",
  PRIO_BUY = "priority|the buy-a-pole arrow's priority|",
  MAIN_HAND = "slot|the main-hand slot|",
  SEED_NEAR_YD = "yd|a seed is a pool spawn out in the water: this close counts as at the water|",
  SWIM_EVERY = "s|swimming samples this often|",
  SAFE_YD = "yd|a hostile spawn this close ...|",
  SAFE_BELOW = "levels|... at or above your level minus this makes the water unsafe|",
  AHEAD_STEPS = "steps|the whole-route scan: steps|",
  AHEAD_EVERY = "s|... and its cache seconds|",
  ROUTE_DETOUR = "s|there and back: water this close to a route stop is on the route|",
  WORTH_FACTOR = "x|a zone whose skill-ups run slower than this is not worth a stop|",
  MIN_GAIN = "s|a pole upgrade must save at least this after its gold|",
  GETAWAY_OK = "share|below this share caught a zone is getaway-heavy: name the lure it needs|",
})

-- dungeon/Pos.lua: the position estimate inside an instance (#847)
R("DungeonPos", DR.Dungeon.Pos.K, {
  NP_YD = "yd|a nameplate's range when the nameplateMaxDistance CVar is unreadable: a seen mob's spawn is within it|ESTIMATE",
  NEAR_YD = "yd|the target within CheckInteractDistance 3 (duel) is this near|-",
  FOLLOW_YD = "yd|the target within CheckInteractDistance 4 (follow) is this near|-",
  KILL_MELEE_YD = "yd|a mob you killed with a melee hit last stood this near|ESTIMATE",
  KILL_RANGED_YD = "yd|a mob you killed with a spell or shot last stood this near|ESTIMATE",
  KILL_SEC = "s|a death this soon after your hit is your kill|-",
  WANDER_YD = "yd|a mob stands this far from its spawn point (added to every range)|ESTIMATE",
  STEP_YD = "yd|the sample grid of the area every range agrees on|-",
  MAX_CAND = "points|candidate spawn points tried per fix (the rarest seen npc's)|-",
  RUN_YDS = "yd/s|the radius grows this fast with no facing to reckon with|ESTIMATE",
  DRIFT = "share|dead reckoning's radius growth per yard moved (strafing, backpedal)|ESTIMATE",
  TICK = "s|the estimate is updated this often inside an instance|-",
  LEARN_YD = "yd|a fix this tight teaches its sub-zone's box (a spawn uid is learned when one spawn of its npc can match)|-",
  ZONE_PAD = "yd|a candidate this far outside its sub-zone's learned box loses|ESTIMATE",
  ZONE_MIN = "fixes|a sub-zone's learned box constrains after this many fixes|-",
  DT_MAX = "s|at most this long a step of dead reckoning (a load screen or a frame stall moves nothing)|-",
  PROBES = "snapshots|the probe snapshots kept per instance map in DingRushDB.dpos[map].probe (#850)|-",
  PROBE_SEC = "s|the second probe snapshot this long after entering|-",
  SEED_YD = "yd|the radius of the first estimate at the entrance you came in by|ESTIMATE",
  AREA_YD = "yd|the largest radius of an estimate pinned to its sub-zone's WMO rooms (#850)|ESTIMATE",
  RESTORE_SEC = "s|after a /reload inside, the last estimate is restored when younger than this|-",
  OUT_SEC = "s|the open-world position recorded before a load screen picks the entrance when younger than this|-",
})
