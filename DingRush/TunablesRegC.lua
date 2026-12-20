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
  BOSS_YD = "yd|a boss newly down is a fix this near its spawn (#866)|ESTIMATE",
  PULL_YD = "yd|a boss pull (ENCOUNTER_START) is a fix this near its spawn (#880)|ESTIMATE",
  YOU_YD = "yd|shift-click on the dungeon map sets the position this near the walk node clicked (#880)|-",
  ROUTE_DRIFT = "share|with no facing but moving, the estimate follows the route to the next boss; its radius grows this per yard (#880)|ESTIMATE",
  ROUTE_MAX = "yd|the route is followed only while the radius is below this; wider, the radius grows with every yard run (#880)|ESTIMATE",
  DOOR_YD = "yd|a sub-zone change between two rooms of the floor plan is a fix this near their door (#1004)|ESTIMATE",
  DOOR_SEC = "s|the map footer says which door you just came through for this long after it (#1004)|-",
  RESTORE_SEC = "s|after a /reload inside, the last estimate is restored when younger than this|-",
  OUT_SEC = "s|the open-world position recorded before a load screen picks the entrance when younger than this|-",
})

-- dungeon/MapRun.lua: the words under the dungeon map (#902, #1019); sizes in pixels
R("DungeonRun", DR.Dungeon.RUN, {
  SHOW = "rows|the next bosses listed under the map: the next-step line and the quieter rows after it|owner decision (#1019)",
  ROW_H = "px|a small line's height (the wrap estimate when the game cannot measure)|-",
  LOOT_SEC = "s|a boss's upgrade check is kept this long between redraws|-",
  NEXT_H = "px|the next-step line's height|-", CHAR_W = "px|a small letter's width in the wrap estimate|-",
  NEXT_CW = "px|a letter's width on the next-step line in the wrap estimate|-",
  GAP = "px|the space between the map and the text|-", TOP = "px|the title row above the map|-",
  PAD_B = "px|the space under the text, clear of the corner grip|-", MORE_W = "px|the More button's width|-",
  LINK_YD = "yd|a plan stairs or ramp mark this near a level change names it (\"down the stairs\")|-",
})

-- Situational gear (#938): the resistance tie-break and the kept raid pieces (gear/Situational.lua).
R("GearSituational", DR.GearSituational.K, {
  RES_TIE = "score %|one resistance point's worth: only breaks ties, under one point of any priced stat|owner decision (#938)",
  RES_CAP = "points|at most this much of a piece's resistance counts in the tie-break|",
  NAMES = "fights|a set's line names this many fights, then +N|",
})

-- dungeon/Plan.lua: the floor plan's styles (#998); alphas 0..1, widths and sizes in pixels
R("DungeonPlan", DR.Dungeon.PLAN, {
  FILL_R = "0-1|your level's floor fill, red|owner taste", FILL_G = "0-1|... green|owner taste",
  FILL_B = "0-1|... blue|owner taste", FILL_A = "alpha|your level's floor fill|owner taste",
  LINE_R = "0-1|the outlines, red|owner taste", LINE_G = "0-1|... green|owner taste", LINE_B = "0-1|... blue|owner taste",
  LINE_A = "alpha|your level's outline|owner taste", LINE_W = "px|your level's outline width|owner taste",
  BELOW_FILL_A = "alpha|the floor fill of the level just below yours|owner taste",
  BELOW_LINE_A = "alpha|the outline of the level just below yours|owner taste",
  BELOW_LINE_W = "px|the outline width of the levels below|owner taste",
  BELOW_STEP = "x|each level further down: its alphas times this|owner taste",
  ABOVE_LINE_A = "alpha|the ghost outline of the levels above (never filled)|owner taste",
  ABOVE_LINE_W = "px|the ghost outline width|owner taste",
  LINK_R = "0-1|a stairs or ramp mark of your level, red (amber accent)|owner taste", LINK_G = "0-1|... green|owner taste",
  LINK_B = "0-1|... blue|owner taste", LINK_A = "alpha|a stairs or ramp mark of your level|owner taste",
  LINK_OTHER_A = "alpha|a stairs or ramp mark between two other levels, grey (0: none)|owner taste",
  LINK_W = "px|the mark's stroke width|owner taste", LINK_SIZE = "px|the mark's chevron width|owner taste",
  DOOR_A = "alpha|a doorway dot on your level|owner taste", DOOR_SIZE = "px|the doorway dot's size|owner taste",
  LABEL_A = "alpha|a room name on your level|owner taste",
  LABEL_OTHER_A = "alpha|a room name on another level (0: none)|owner taste",
  LIFT = "x|height exaggeration of the tilted view when the view sets none (#996)|",
  PAD = "px|the margin outside the window still drawn (culling)|",
  TILT = "rad|the 3D view's tilt (the View button, #1002)|owner taste",
  NEXT_FILL_A = "alpha|tilted big plan (#1061): the floor fill of the level the next leg leads to|owner taste",
  NEXT_LINE_A = "alpha|... that level's outline (cut where it lies over or under yours)|owner taste",
  NEXT_LINE_W = "px|... that level's outline width|owner taste",
  OTHER_LINE_A = "alpha|... every other level's outline, never filled (cut over yours or the next)|owner taste",
  OTHER_LINE_W = "px|... every other level's outline width|owner taste",
  MASK_PX = "px|... the grid cell of the cut (your level's and the next one's picture)|",
  OCC_Z = "yd|... a part of a level this much higher hides the outline of the same level under it|",
  MIN_RUN_PX = "px|... a cut line's leftover stub shorter than this is not drawn|",
  BIG_LEVELS = "levels|a plan with this many levels is big (the tilted view is calmed)|",
  BIG_YD = "yd|... or with 2+ levels and a box diagonal this long|",
  NEXT_STEP_Z = "yd|the next leg's level is looked up where its height moved this much (and at its end)|",
  LEVEL_CELL = "yd|the grid cell PlanLevelAt files the floor quads in (#1067: speed only, same answer)|",
  SOFT_R = "0-1|the soft edge of an outdoor dungeon's area (#1068, not a wall), red|owner taste",
  SOFT_G = "0-1|... green|owner taste", SOFT_B = "0-1|... blue|owner taste",
  SOFT_K = "x|... its alpha: its level's outline alpha times this|owner taste",
  SOFT_W = "px|... its width at most|owner taste",
  SOFT_MIN_A = "alpha|... not drawn under this (the far levels' soft edges)|owner taste",
  WET_R = "0-1|water you swim on (#1076): a darker flat grey than the floor, red|owner taste",
  WET_G = "0-1|... green|owner taste", WET_B = "0-1|... blue|owner taste",
  WET_K = "x|... its alpha: its level's fill alpha times this|owner taste",
  FOLLOW_AHEAD = "yd|the follow camera frames you and the point this far along the next leg (or its boss when nearer)|",
  FOLLOW_MIN = "px/yd|the follow camera's widest zoom|",
  FOLLOW_MAX = "px/yd|the follow camera's closest zoom|",
  FOLLOW_MARGIN = "share|the follow camera keeps you and the goal this share of the window inside its edges|",
  FOLLOW_BACK = "s|follow comes back this long after the last drag or wheel turn|",
  FOLLOW_EASE = "s|the follow camera's ease to its target|",
  BTN_VIEW_W = "px|the View (2D/3D) button's width|",
  BTN_BACK_W = "px|the Recentre button's width|",
  BTN_GAP = "px|the gap between the header buttons|",
})

-- dungeon/MapRoute.lua: the route's dots and chevrons (#1003); sizes in pixels at zoom 1
R("DungeonRoute", DR.Dungeon.ROUTE, {
  CHEVRON = "dots|every this many dots of the next leg one is a chevron pointing the way|owner taste",
  ARROW_SIZE = "px|the route chevron's size|owner taste",
  OTHER_A = "x|a route dot on another plan level than yours: its alpha times this|owner taste",
  MARCH = "px/s|the dots march toward the goal this fast (0: still)|owner taste",
  MAX = "pieces|path pieces recorded at most|", MAX_DOTS = "dots|route dots drawn at most|",
  MAX_ARROWS = "chevrons|route chevrons drawn at most|", SHOW = "legs|the legs to this many next bosses are drawn (#902)|",
})

-- dungeon/MapArt.lua: the you-marker (#1003)
R("DungeonMarks", DR.Dungeon.ART_MARK, {
  YOU_TIGHT = "yd|an estimate within this is a dot in a ring; wider a soft disc|owner decision (#1003)",
  YOU_DOT = "px|the you-dot's size|owner taste", YOU_RING = "px|the ring round the you-dot|owner taste",
  YOU_DISC = "px|a wide estimate's soft disc at most|owner decision (#1003)",
  YOU_DISC_A = "alpha|the soft disc|owner taste",
})

-- dungeon/PlanGround.lua: the terrain picture under an outdoor dungeon's plan (#1068)
R("DungeonGround", DR.Dungeon.GROUND, {
  ALPHA = "alpha|the ground picture|owner taste", TINT = "0-1|the ground picture's colour times this (dark)|owner taste",
  SUB = "sublevel|the picture's BACKGROUND draw sublevel (under the plan's fills)|-",
  SEAM = "px|tiles overlap by this, so no seam shows|-",
  FILL_K = "x|the floor fill's alpha times this over a ground picture|owner taste",
})

-- dungeon/MapGuide.lua: the stairs marks on the next leg (#1003)
R("DungeonGuide", DR.Dungeon.GUIDE, {
  CLIMB_DZ = "yd|a stairs mark where the route climbs or drops this much...|owner decision (#1003)",
  CLIMB_D = "yd|...within this many yards of path|owner decision (#1003)",
  STEP_GAP = "yd|no second mark the same way within this of the last|-",
  ROOM_R = "yd|a climb's far end names the room within this|-", LABELS = "labels|stairs labels in view at most|owner decision (#1003)",
  LEVEL_CHARS = "bytes|a plan level's name on the level button is cut to this, with an ellipsis|fits the 130 px button (#1031)",
})

-- The craft jobs' settling (prof/Core.lua, #1011): a change starts its build at once, a burst is one more build after it.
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
