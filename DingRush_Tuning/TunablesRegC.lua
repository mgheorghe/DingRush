-- DingRush: the tunables registry's fourth part: the per-spec table's, Fishing's, the version check's, the quest actions' and Go live's; same doc format as TunablesReg.lua.
local DR = DingRush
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

-- alerts/Radar.lua: the named-mob radar (#88) and its sighting's price (#810)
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

-- Profession mode, skinning (prof/ProfModeSkin.lua, #822): /dr profession skinning's beast-to-beast loop.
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

-- Situational gear (#938): the resistance tie-break and the kept raid pieces (gear/Situational.lua).
R("GearSituational", DR.GearSituational.K, {
  RES_TIE = "score %|one resistance point's worth: only breaks ties, under one point of any priced stat|owner decision (#938)",
  RES_CAP = "points|at most this much of a piece's resistance counts in the tie-break|",
  NAMES = "fights|a set's line names this many fights, then +N|",
})

-- The craft jobs' settling (prof/Core.lua, #1011): a change starts its build at once, a burst is one more build after it.
R("ProfGate", DR.ProfGate.K, {
  ACCEPT_ONWAY = "switch|a Camping 101 quest is taken for mats you get on the way only, priced with its crafts and stops (#1502)|",
})
R("CraftJobs", DR.Craft.JobK, {
  SETTLE = "s|a new advice or keep index build starts at least this long after the last one landed|-",
})

-- Model.lua: a dungeon run (#1053); the tools read CLEAR_MIN from docs/TUNABLES.md
R("ModelDungeon", DR.Model.DUNGEON, {
  GROUP_XP = "share|a kill's XP in a party of 5 over its solo price|measured", KPM = "kills/min|kills a minute of clear|measured",
  ML_OFF = "levels|the mobs' mean level against the window's centre|measured", ELITE = "share|the kills that are elites|measured",
  TRAVEL_IN = "min|from the group found to inside|measured", HOP = "min|from one wing's door to the next one's|measured",
  DEATHS = "deaths|a run|measured", COIN_KILL = "copper|a kill's coin and vendor loot at COIN_LEVEL|measured",
  COIN_LEVEL = "level|where COIN_KILL was measured|", UPGRADE_P = "upgrades|a run, with no per-item data|measured",
  SPREAD = "share|display only: the group moves a run's XP an hour this much|measured",
  GEAR_SEC = "s|an upgrade saves this much play, with no per-item data|ESTIMATE",
  CLEAR_MIN = "min|the clear of a dungeon with no time of its own|measured",
  CLEAR_N0 = "runs|measured runs that move a clear half way from the data's|", LEARN_N0 = "runs|your own runs that move a learned factor half way|",
  PARTY = "players|the party the measurements are of|",
})

-- route/nav/OwnArrow.lua (#1210): DingRush's own turn arrow.
R("NavOwnArrow", DR.Nav.OwnArrowK, {
  RATE = "s|the arrow turns and its distance updates this often (nothing runs while it is hidden)|",
  SIZE = "px|the arrow's art|",
  ARRIVE_OUT = "yd|after arriving, the arrow shows again only this far past the arrival radius|",
})

-- VersionCheck.lua (#652, #1159): the version check and its hidden channel.
R("VersionCheck", DR.VersionCheck.K, {
  THROTTLE_SEC = "s|one version message per channel (guild, party, raid) at most this often|",
  LOGIN_SEC = "s|the first version message waits this long after login|",
  CHAN_SEC = "s|#1159: the hidden channel's join waits this long after login, and between looks for General|",
  CHAN_TRIES = "n|looks at the channel list while General is not in before the channel joins anyway|",
  SLOTS = "n|channels a character can be in: all taken, no version channel|the client's limit",
  REPLY_MIN = "s|an older version heard on the channel is answered after a random wait from this|",
  REPLY_MAX = "s|to this|",
  ECHO_SEC = "s|a channel send not heard back by then is a miss|ESTIMATE",
  MISSES = "n|channel sends in a row with no echo before the channel is left for the session|",
  BLOCK_SEC = "s|a blocked action this soon after a channel call is that call|",
})

-- data/RecorderConfusion.lua (#1223): when a leg marks a spot, and what a jump is.
R("RecorderConfusion", DR.Recorder.ConfK, {
  SLOW_X = "x|a route step's leg over this many times its estimate marks the spot (sl, #1223)|",
  SLOW_MIN = "s|... when it also took this long|",
  STAND_YD = "yd|standing this near the step's target counts as looking for it|",
  STAND_MARK = "s|one such stand this long marks the spot|",
  MAP_PAIR = "s|the world map opened twice within this marks the spot|",
  JUMP_YD = "yd|two position samples further apart than this are a jump (jp)|",
  JUMP_SPEED = "yd/s|slower than this between two samples is a ride, not a jump|",
  JUMP_GAP = "s|samples further apart in time tell no jump|",
  JUMP_QUIET = "ticks|after a flight, death, Hearthstone or instance a move is theirs|",
  JUMP_BOAT = "ticks|the same after a boat|",
  JUMP_SPELL = "s|a spell cast this soon before a jump is named in it|",
})

-- route/Ways.lua (#1220): where you stand on the waypoint chain to a target
R("Ways", DR.Ways.K, {
  OFF_YD = "yd|farther than this from a joined chain the arrow goes to its nearest link; beyond a rune you are on its far side within this|ESTIMATE",
  PASS_YD = "yd|a place link (inside, walk, door) this close is passed|ESTIMATE",
  STEP_YD = "yd|a jump counts as the rune's when the position a second before was this close to it|ESTIMATE",
  LAND_YD = "yd|... and the position after it this close to the landing|ESTIMATE",
})

-- route/Actions.lua (#115, #1347)
R("Actions", DR.Actions.K, {
  GO_YD = "yd|a quest's place farther than this makes Go the first action (a COMPLETE's radius 80 plus 30 of hysteresis)|",
  SPOT_SEC = "s|a use action's nearest use spot is looked up at most this often (#1347)|",
})

-- Stream.lua, StreamTest.lua (#504): Go live.
R("Stream", DR.Stream.K, {
  EVERY = "s|one status line this often while Go live is on and something changed|#504",
  IDLE = "s|the log path's status line this often while nothing changed|",
  HELD = "bytes|a log's text the game holds in memory before it writes it all to the file|measured 30 Dec 2026 (#1323)",
  PAD = "chars|one filler line after a status line, so the held text passes HELD|the client cuts a line at 4,089",
  OVER = "bytes|what the client adds to a log line: the stamp, the tag, the line end|measured",
  SLACK = "bytes|filler past HELD|",
  REC_MAX = "chars|a record longer than this is left out of the live feed (#1411)|",
  REC_QUEUE = "n|feed records kept for the next write; past it the oldest is dropped|",
  HOLD_SEC = "s|no lines after the game blocked one out of a fight, or after the log refused one|#1323",
  LOGIN_SEC = "s|after login the stream waits this long for the chat system|",
  JOIN_SEC = "s|no private channel after this long: the lines go as whispers to yourself|",
  MISSES = "n|channel lines in a row that do not come back before the lines go as whispers|",
  EVENTS = "n|events (hand-in, accept, level, death) one line carries at most|",
  QUEUE = "n|events kept for the next lines|",
  MAXLEN = "n|characters of a line|chat takes 255",
})
R("StreamTest", DR.Stream.Test.K, {
  ROUNDS = "n|marker lines /dr stream test posts per path|",
  GAP = "s|between its rounds|",
  SYNC = "s|between looks at the clock while its second tick is caught|",
  WAIT = "s|after the last round before the summary|",
})
-- ReplanCave.lua (#1428): two objectives in one cave, the deep one first.
R("ReplanCave", DR.Replan.Cave.K, {
  WAY_YD = "yd|a cave's spawn this close to the line between two objectives is fought on the way|ESTIMATE (one recording, 30 Dec 2026)",
  DEEPER_YD = "yd|the deeper of two objectives is at least this much farther from the mouth|ESTIMATE",
  KILL_MIN = "s|a kill on the way that counts for nothing costs at least this, however well its XP pays|ESTIMATE",
})

-- The travel network's numbers without the router's cost model (route/travelnet/Core.lua, #1054).
R("TravelDefaults", DR.TravelNet.DEF, {
  RUN = "yd/s|the walk's speed when the router's cost model is not there|",
  PATH_NEAR = "x|a short straight line times this is the walk (without the router's model)|measured (#1054, tools/walk_measure.py)",
  PATH_FAR = "x|a long straight line times this is the walk (without the router's model)|measured (#1054, tools/walk_measure.py)",
  PATH_YD = "yd|the length where the path factor turns from near to far|",
  MOUNT_YD = "yd|a walk this long is ridden when mounted|",
})
