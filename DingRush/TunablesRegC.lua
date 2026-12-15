-- DingRush: the tunables registry's fourth part (#261, #797): the per-spec table's; same doc format as TunablesReg.lua.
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
