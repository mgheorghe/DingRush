-- DingRush: the tunables registry's second part (#261): the constants that moved out of file locals (nav, live, prof,
-- ui, plan, Group, Role, Hints) and the table fields of the travel graph, roads, map, duo and the rest; same doc format
-- as TunablesReg.lua.
local _, DR = ...
local R = DR.Tunables.Register

-- nav/Core.lua
R("NavCore", DR.Nav.CoreK, {
  RUN_SPEED = "yd/s|the walk's speed on foot until a measured one exists|",
  ARRIVE_YARDS = "yd|a RUN step without a radius is reached this close|",
  TRAINER_YARDS = "yd|at the class trainer: this close|",
  GATE_LOOKAHEAD = "steps|steps searched ahead for a level-gated ACCEPT|",
  GATE_MAX_KILLS = "kills|the level-gate hint shows only when it is at most this many kills|",
  GATE_MAX_XP = "xp|... or this much XP when the mob XP is not known|",
  ACCEPT_AHEAD = "steps|route quests whose ACCEPT step is at most this far ahead are auto-accepted|",
  KILL_RING = "kills|the last kill XP values kept|",
  FLY_DEST_YARDS = "yd|a flight's destination is reached this close|",
  GIVER_YARDS = "yd|at the quest giver when the step has no NPC id to compare|",
  FP_YARDS = "yd|GETFP: the taxi map opened this close to the step counts|",
  HUB_YARDS = "yd|a derived hub: consecutive steps on one map within this of the first|",
  REROUTE_FAR = "yd|re-sequence only when the current step is farther than this (or elsewhere)|",
  REROUTE_NEAR = "yd|... and a ready step is within this|",
  REROUTE_AHEAD = "steps|steps looked at when re-sequencing|",
})

-- nav/Arrow.lua
R("NavArrow", DR.Nav.ArrowK, {
  LIVE_ARROW_PRIO = "priority|a live arrow at this priority or above takes over from the step|",
  AREA_HYSTERESIS = "yd|a step's area is left only past its radius plus this|",
  PIN_MOVE_YARDS = "yd|the map pin is re-placed only for a bigger move|",
  HUNT_PIN_YARDS = "yd|a moving hunt target stays on TomTom unless it is this far|",
  DOCK_YD = "yd|leaving a dock this close starts a boarding|",
  BOARD_YD = "yd|still at the dock within this (there: three times this)|",
  BOARD_GRACE = "s|a boarding is dropped this long after the ride's time|",
  ASK_AHEAD = "steps|looked at for the route's next flight|",
  ASK_WAYS = "count|placed steps whose way is asked about a flight|",
})

-- nav/Town.lua
R("NavTown", DR.Nav.TownK, {
  MANUAL_HOLD = "s|a quest focus set by hand holds this long|",
})

-- nav/Goto.lua
R("Goto", DR.Goto.K, {
  TTL = "s|a goto older than this is not put in front of a new plan any more|",
  MAX_CHAIN = "steps|prerequisites walked back from the quest asked for|",
  MAX_LIST = "count|candidates named when a name is ambiguous|",
})

-- nav/Hearth.lua
R("NavHearth", DR.Nav.HearthK, {
  HEARTH_OVERHEAD = "s|the Hearthstone's cast and loading, for the saving|ESTIMATE",
  HEARTH_MIN_SAVE = "s|a Hearthstone is advised when it saves at least this|",
  PATH_FACTOR = "x|a straight line times this is the walk|",
  LONG_TRIP = "s|assumed trip when the target is on another continent|ESTIMATE",
  HEARTH_CD_DEFAULT = "s|the cooldown assumed when the game gives none|",
  HERE_YARDS = "yd|pre-hearth: the current step is around here|",
  LEAVE_YARDS = "yd|pre-hearth: a step this far away is where the route leaves|",
  INN_HUB_YARDS = "yd|steps this close to an inn are its hub|",
  INN_NEAR_YARDS = "yd|standing at the innkeeper|",
  BIND_PULL_YD = "yd|the route's bind this close is done now, in the same pass through the hub|",
  BIND_LOOK = "steps|steps looked at for the bind advice|",
  BIND_FAR_YARDS = "yd|the current bind is far from a step beyond this|",
  TARGETS = "steps|positional steps compared for the Hearthstone hold|",
  LOOK = "steps|... within this many steps|",
})


-- Group.lua
R("Group", DR.Group.K, {
  WINDOW = "s|the people-looking count covers this long|",
  NEAR_WINDOW = "s|a friendly player seen nearby counts this long|",
  NEAR_MIN = "players|this many nearby players make an offer at a group quest's camp (nobody in chat)|",
  NEAR_LEVELS = "levels|... within this many levels of you|",
  HERE_YD = "yd|at the camp: the quest's route area this close|",
  SCAN_SEC = "s|the chat and nearby scan runs this often|",
  WATCH_SEC = "s|a watched group quest is checked this often|",
  OFFER_SEC = "s|an offer's check runs this often|",
  KEY_MIN = "chars|a key shorter than this matches too much|",
  DELETE_MIN = "chars|keys this long also match with one inner letter missing|",
  FORM_SEC = "s|forming up once someone answers|",
  TRAVEL_SEC = "s|walk to the camp when its place is unknown|",
  DISMISS_SEC = "s|a dismissed offer is quiet this long|",
  POST_SEC = "s|the same LFG post or whisper goes at most once this often|",
  SEC_PER_KILL = "s|a solo kill cycle without a route model|",
  ELITE_MUL = "x|... times this for an elite|",
  DROP_PRIOR = "share|an item's drop chance when the quest gives none|",
})

-- Role.lua
R("RoleWait", DR.RoleWait.K, {
  K = "groups|pseudo-groups behind the base wait|",
  FLOOR_MIN = "min|the least wait the blend gives|",
  CAP_MIN = "min|the most wait the blend gives|",
  HOUR_MIN = "h|the shortest wait in the plan's hours|",
  HOUR_MAX = "h|the longest wait in the plan's hours|",
  FULL = "players|a full party|",
  CHAT_WINDOW = "s|a party this long after your last LFG line came from chat|",
  SAMPLE_MAX = "count|own searches kept|",
  SAMPLE_CAP = "s|a search is kept at most this long|",
  ROLES_SEC = "s|the roles are read again after this|",
})

-- live/Core.lua
R("LiveCore", DR.Live.CoreK, {
  GATHER_SEARCH = "yd|around the player: the farthest node priced|",
  VISITED_SEC = "s|a node you reached may be depleted: not offered for this long|",
  DECLINE_YD = "yd|moved this much farther than your closest node: you passed on it|",
  DECLINE_SEC = "s|a node passed on is quiet this long|",
  SWITCH_YD = "yd|a new node must be this much closer to replace the current one|",
  GATE_LOOKAHEAD = "steps|route steps searched for the next zones and a city|",
  GATE_MAX_GAP = "points|go mine now only when the gate is this close|",
})

-- live/Timed.lua (#324)
R("LiveTimed", DR.Live.Timed.K, {
  SCAN_SEC = "s|after a change of the quest log its timers are read again at most this often|",
  FOCUS_SEC = "s|this long after a timed quest's accept its next step is pulled to NOW (the log has its timer then)|",
  LATE_X = "x|the walk to the timed step times this over the time left: the NOW card says it runs out first|ESTIMATE",
})

-- router/ReplanTimed.lua (#328)
R("ReplanTimed", DR.Replan.Timed.K, {
  FIT_X = "x|a timed quest's accept is offered while the walk from its giver to its hand-in times this fits its time limit|ESTIMATE",
})

-- live/Nodes.lua
R("LiveNodes", DR.Live.NodesK, {
  CONFIRM_SEC = "s|a gathering point you confirmed holds this long|",
  CONFIRM_MINIMAP_YD = "yd|a minimap point confirms within this|",
  CONFIRM_WORLD_YD = "yd|a world point confirms within this|",
  EMPTY_YD = "yd|this close to a spot and nothing gathered in EMPTY_WAIT: empty|",
  EMPTY_CLOSE_YD = "yd|an empty spot counts in the log only from this close (or the target)|",
  EMPTY_WAIT = "s|nothing gathered this long at a spot: empty|",
  EMPTY_SEC = "s|an empty spot is skipped this long|",
  SIDE_QUIET_N = "|hints and nudges per profession shown with no gather, then quiet until a gather|",
  HINT_FOR = "s|a spot's gathering hint stays this long (shown once per spot)|",
  MINED_YD = "yd|after a gather, every spot this close is done|",
  MINED_SEC = "s|... for this long|",
  CONFIRMED_VISITED_YD = "yd|a confirmed estimated point counts as reached from this close|",
  SOFT_EVERY = "s|the Interact Key soft target is read at most this often|",
  SOFT_YD = "yd|a node under the soft target confirms a spot this close|",
  SOFT_AGAIN = "s|each object is confirmed once per this long|",
  NUDGE_YD = "yd|the nudge tips skill-up spots within this|",
  NUDGE_SCAN = "s|the nudge scan runs this often|",
  NUDGE_FOR = "s|a nudge line shows this long|",
  NUDGE_REPEAT = "s|a spot cluster is not nudged again for this long (once per stay)|",
  ALERT_YD = "yd|a confirmed rare or orange node this close alerts and keeps the arrow|",
  ALERT_SEC = "s|an alerted node keeps the arrow this long|",
  FLASH_WAIT = "s|a row not shown yet is tried again for this long|",
  FLASH_BLINKS = "count|the alerted row blinks this many times|",
  FLASH_STEP = "s|between blinks|",
  TRACK_EVERY = "s|the tracking state is read this often|",
  TRACK_HIDE = "s|the track offer hides this long|",
})

-- live/Waste.lua
R("Waste", DR.Waste.K, {
  THRESHOLD = "share|below this share of the route's XP a second a quest is a waste|",
  SEC_PER_KILL = "s|the kill cycle when the one model cannot price the mob|",
  HUB_YD = "yd|a turn-in this close is no walk|",
  NEAR_DONE_SEC = "s|this little work left and the turn-in on the route: nearly done|",
  NEAR_DONE_FRAC = "share|... or this share of the objectives done|",
  CHAIN_FACTOR = "x|a follow-up is valuable when its quest XP factor is at least this|",
  DECLINE_SEC = "s|No in the popup: those quests are quiet this long|",
  CHAIN_DEPTH = "levels|the chain walked downstream of a quest|",
  KEEP_DAYS = "days|a keep-it from the clean-up popup holds this long|",
  DROPPER_MAX = "mobs|an item that drops from more mobs than this has no place: unknown|",
  STAY_QUESTS_MAX = "quests|quests of one stay read for the maps the plan visits|",
  LEVEL_GAP = "levels|a quest this far above you waits (do at ql - 2)|",
})

-- live/Objective.lua
R("LiveObjective", DR.Live.ObjectiveK, {
  PRIOR_N = "kills|pseudo-kills behind a route or QuestieDB drop rate|",
  DRY_ODDS = "share|dry N shows only when N kills in a row without a drop had less than this chance|",
  DRY_MIN = "kills|... and never for fewer kills|",
  PROGRESS_RECENT = "s|an objective that moved this recently is what you are doing|",
  ACTIVE_KILLS = "kills|an area is active with this many kills ...|",
  ACTIVE_WINDOW = "s|... in this window|",
  ACTIVE_HOLD = "s|... and stays active this long|",
  HUNT_NEAR = "yd|closer spawns are around you already|",
  HUNT_SEEN = "yd|a spawn point you came this close to ...|",
  HUNT_SEEN_SEC = "s|... is skipped this long|",
  SPOT_APART = "yd|a step whose objectives' nearest spots are this far apart is in several places: the arrow takes the nearest open one|",
  SPOT_SWITCH = "yd|... and keeps its objective unless another is this much nearer|",
  HUNT_AT_YD = "yd|the hunt arrow walks the spawns this close to the router's chosen camp first (#363)|",
})

-- live/Radar.lua
R("LiveRadar", DR.Live.RadarK, {
  CONTEST_EVERY = "s|plate samples of a hunt area's competition every this often|",
  TP_EVERY = "s|the tap and player scan runs this often|",
  CONTEST_HOLD = "s|contested: over half tapped or 2+ players for this long|",
  CONTEST_EMPTY = "s|... or the camp empty this long|",
  CONTEST_FRESH = "s|Contest() returns nothing for an older sample|",
})

-- live/Town.lua
R("LiveTown", DR.Live.TownK, {
  TOWN_YD = "yd|this close to a repair NPC or innkeeper counts as in town|",
  TOWN_NEAR_YD = "yd|... or the needed NPC is this close (out of combat)|",
  WELL_FED_EVERY = "s|the Well Fed check runs this often|",
})

-- live/Bags.lua
R("LiveBags", DR.Live.BagsK, {
  SECONDARY_TRAIN_QUIET = "s|after visiting a trainer, a low-skill visit is not suggested again for this long|",
  HOLD_SEC = "s|a sell or keep decision holds this long per item|",
  CHAIN_DEPTH = "levels|a bag item kept as a mat is followed this many recipes deep|",
})

-- Hints.lua
R("Hints", DR.Hints.K, {
  MAX_DOORS = "count|doors kept per target|",
  DOOR_RECENT = "s|a door crossed this long before reaching the target is its door|",
  DOOR_NEAR_YD = "yd|... and this close to it|",
  DOOR_MERGE_YD = "yd|doors closer than this are one|",
  LEARN_AGAIN = "s|one target counts once this often|",
})


-- train/Train.lua
R("TrainWait", DR.Train.WaitK, {
  SOON_FRAC = "share|something to train now: wait for the next level only when this share of the level is left|",
  SOON_STEPS = "steps|... and this many steps ahead cover it|",
  AHEAD = "steps|steps looked at for the XP that reaches the level|",
  LOOK_LEVELS = "levels|levels looked at for the next spells|",
  LEAVE_YD = "yd|a step this far from the trainer leaves the area|",
  MAX_WAITS = "moves|moves of one TRAIN step at one level|",
  SEEN_SEC = "s|a trainer window read counts this long, at the level it was read at|",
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
  CATCH_AT_MIN = "share|the share caught at a zone's minimum skill, linear to all at no-getaway|ESTIMATE",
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

-- ui/Prof.lua
R("UIProf", DR.UI.ProfK, {
  PROF_HOLD_SEC = "s|a profession row stays this long after it stops mattering|",
  PROF_GAIN_SEC = "s|a skill-up keeps its row this long|",
  STATION_YD = "yd|a forge or an anvil this close|",
  FIRE_YD = "yd|a cooking fire this close|",
  WATER_YD = "yd|known fishing water this close|",
  FISH_SOON_YD = "yd|the water the fishing advice picked is this close: on the way there|",
  SOURCE_YD = "yd|the profession's trainer or the row's vendor this close|",
  FIRE_MERGE_YD = "yd|learned fires closer than this are one|",
})

-- ui/Core.lua
R("UICore", DR.UI.CoreK, {
  NEAR_YD = "yd|a target this close is here: the where row names your own subzone|",
  OBJECT_NEAR = "yd|an object farther than this gets its place in the objective|",
  NEXT_STEPS = "rows|step rows on the NEXT card, one step a row (2nd to 6th by default; at most 7)|",
  OBJ_ROWS = "rows|objective rows on the NOW card; past it the last row sums up the rest (at most 6)|",
  TRAVEL_SHOW_SEC = "s|a walk or a ride this long is a travel leg on the NOW card|",
  TRAVEL_AFTER_SEC = "s|the run after a flight, boat or hearth is said from this long|",
  RIDE_NEAR = "yd|the ride rows say here this close to the master|",
  ADVICE_FRESH = "s|the router's decisions in the tip row are at most this old|",
  LEVELUP_EVERY = "s|the level-up estimate is recomputed at most this often|",
  LEVELUP_OWN_MIN = "min|active minutes over which the plan's rate blends into yours|",
})

-- ui/Tiles.lua
R("UITiles", DR.UI.TilesK, {
  HERE_EVERY = "s|the here scan runs this often once moved|",
  HERE_IDLE = "s|... or this often when not moved|",
  HERE_MOVE_YD = "yd|moved this far since the last scan|",
})

-- plan/Swap.lua
R("PlanSwap", DR.Plan.SwapK, {
  OPT_BACK = "levels|the lowest level an open option's bracket can start at below yours|",
  POOL_UP = "levels|the pool holds the options open from the stay's level to this many levels above it|",
})

-- plan/Repair.lua
R("PlanRepair", DR.Plan.RepairK, {
  REPAIR_REC = "count|the repair record keeps the last this many entries|",
})


-- live/Errands.lua
R("LiveErrands", DR.Live.ErrandsK, {
  BAG_RATE = "stacks/h|stacks an hour the plan fills; the observed rate counts when larger|ESTIMATE",
  URGENT_DUR = "share|durability under this on an item makes repair urgent|",
  URGENT_DUR_AVG = "share|... or under this on average|",
  SOFT_KEEP_SEC = "s|a bag errand or class training already shown stays while its detour is within this|",
  DEFER_KEEP_SEC = "s|the stop scan looks down the route this many planned seconds|",
  STOP_LOOK = "steps|steps looked at for a stop on the way|",
  STOP_EVERY = "s|the stop scan runs this often|",
  FLY_YPS = "yd/s|a flight's speed for the stop scan|ESTIMATE",
  SERVED_SEC = "s|after a vendor visit the errands count as served this long|",
})

-- prof/Merchant.lua
R("Merchant", DR.Craft.MerchantK, {
  UNCONFIRMED_SEC = "s|an unconfirmed trainer counts this much farther than a confirmed one|",
})


-- Table fields the registry reads live: the travel graph, the roads, the map, the gathering curve, the duo link,
-- the dungeon quests, the trainer wait, the hunt competition and the router's model defaults.
R("TravelNet", DR.TravelNet.K, {
  FLY_TAKE = "s|at the flight master: the map and the click|",
  FLY_OVER = "s|the flight prior's overhead when TRAVEL_DATA.fly has none|ESTIMATE",
  FLY_SPEED = "yd/s|the flight prior's speed when TRAVEL_DATA.fly has none|",
  FLY_CURVE = "x|the flight prior's route curve when TRAVEL_DATA.fly has none|",
  LAND_YD = "yd|a landing farther than this from the destination was cut short|",
  FLY_MAX = "s|a longer flight is not one|",
  FLY_KEEP = "count|the running mean weighs a new flight at least 1 over this plus 1|",
  AT_NODE_SEC = "s|the time at a node of the graph: a stop there|",
  HEARTH_CAST = "s|the Hearthstone's cast|",
  HEARTH_GAIN = "s|what the Hearthstone must save to be the way (the cooldown it spends)|",
  BOAT_SPEED = "yd/s|a boat's speed without TRAVEL_DATA.boat|ESTIMATE",
  NEAR_YD = "yd|a graph node this close to a point counts as reached from it|",
  CACHE_MAX = "count|cached legs before the cache starts again|",
  SIG_SEC = "s|the graph's signature is checked this often|",
  RES = "cells|cache cells per percent of a map|",
  BORDER_YD = "yd|a border's two ends at most this far apart|",
  DERIVED_PEN = "s|a zero-confidence derived border adds this|",
  ROAD_MIN_YD = "yd|shorter walks are straight|",
  PLAN_ROADS = "count|new road searches per live plan|",
  PLAN_QUEUE = "count|the walks past that budget a plan hands to the roads job|",
  REACH_MEMO = "points|reach kept per point on the graph before it starts again|",
  SOLVE_EVERY = "nodes|the roads job's solve pauses every this many nodes scanned or rows read|",
  SKIP_SEC = "s|a leg the roads job is working on is not solved again for this long|",
})

R("TravelDefaults", DR.TravelNet.DEF, {
  RUN = "yd/s|the walk's speed when the router's cost model is not there|",
  PATH_NEAR = "x|a short straight line times this is the walk (without the router's model)|",
  PATH_FAR = "x|a long straight line times this is the walk (without the router's model)|",
  PATH_YD = "yd|the length where the path factor turns from near to far|",
  MOUNT_YD = "yd|a walk this long is ridden when mounted|",
})

R("Roads", DR.Roads.C, {
  K = "count|nearest graph nodes tried at each end of a walk|",
  ENTER_YD = "yd|at most this far from a road to enter the graph|",
  OFF = "x|the price of a yard off the roads|",
  MAX_EXPAND = "nodes|the road search's node budget|",
  CACHE = "legs|cached legs before the cache starts again|",
  CELL = "yd|the road index's cell size|",
  JOIN = "yd|learned walks this close to a node join it|",
  JUMP_YD = "yd|an edge longer than this is a ride (tram, boat, flight), not a walk|",
  LEARN_TICK = "s|the walking learner looks this often|",
  LEARN_MIN = "yd|a stretch of at least this is learned|",
  LEARN_SPEED = "yd/s|a stretch faster than this is not walking|",
  LEARN_GRID = "yd|learned walks snap to this grid|",
  CAP = "edges|learned edges kept, the oldest go first|",
  REBUILD = "s|the graph is built again at most this often when learned edges could not go in|",
  BUILD_STEP = "nodes|the graph build pauses every this many|",
  WALK_DROP = "s|the walk factors are worked out again at most this long after the first change|",
  NEAR_MEMO = "yd|the near-node memo's reach|",
  PAUSE_EVERY = "nodes|the road search pauses every this many expansions|",
  JOB_PAUSE_EVERY = "nodes|... and in the roads job every this many|",
  WALK_CACHE = "legs|cached walk legs before the cache starts again|",
  WALK_EXPAND = "nodes|a walk's road search stops after this many nodes|",
  JOB_MS = "ms|the roads job's work a frame|",
  JOB_BIG_MS = "ms|... while a graph is made|",
  JOB_MAX = "tasks|queued tasks of the roads job at most|",
})

R("Map", DR.Map.C, {
  MAIN = "steps|route steps drawn on the map|",
  ALT = "steps|steps of the alternative drawn|",
  FAR_YD = "yd|a leg to another map this far is far|",
  TICK = "s|the map redraws this often|",
  MOVED = "units|a move this big redraws the pin|",
  PIN = "share|a pin's size, of the canvas width|",
  PIN_NEXT = "share|the next pin's size|",
  PIN_ALT = "share|the alternative's pin size|",
  W = "px|the canvas width when the frame has none|",
  H = "px|the canvas height when the frame has none|",
  ARROW = "share|the arrow's size, of the canvas width|",
  ARROW_ALT = "share|the alternative's arrow|",
  ARROW_R = "share|the arrow art's fill of its box|",
  BADGE = "share|the number badge's size|",
  BADGE_R = "share|the badge's place on the arrow|",
  FONT = "share|the badge font's size|",
  GAP = "share|the gap between an arrow and its leg|",
  SHORT = "share|a leg shorter than this gets no arrow|",
  ALT_ALPHA = "alpha|the alternative's opacity|",
  DOT = "share|a leg dot's size|",
  DOT_ALT = "share|the alternative's dot size|",
  DOT_STEP = "share|the space between two dots|",
  MAX_DOTS = "count|dots per draw at most|",
})

R("GatherCurve", DR.Plan.GATHER_K, {
  nodeSec = "s|a quest-path node takes this: the step off the path and the work|ESTIMATE",
  errandSec = "s|the walk to the profession trainer inside a stop's town|ESTIMATE",
  take = "share|a node is taken while its chance of a point is this or more|ESTIMATE",
  waitLevels = "levels|a rank due at stops with no trainer of it waits this many levels for one|",
  tripSec = "s|... then it is a trip of this many seconds|measured",
  stopYd = "yd|a trainer this close to a stop's NPC is at the stop|",
  dungeon = "share|of a stage's quest-path nodes a dungeon run passes; 0: none, and no catch-up for it|#404",
  ahead = "levels|a stage's nodes are also the veins the level rule gives this many levels on, once the skill mines them|ESTIMATE",
})

R("Duo", DR.Duo.K, {
  PREFIX = "text|the addon message prefix|",
  V = "version|the snapshot format|",
  MSG_MAX = "bytes|an addon message holds 255 bytes|",
  STALE_DAYS = "days|a snapshot older than this plans solo|",
  PART_SEC = "s|a set whose parts have not all come by then is dropped|",
  DONE_MAX = "count|completed quests sent at most|",
  SEND_SEC = "s|one set every this many seconds at most|",
  LEAD_GAP = "levels|the partner leads when this many levels below you|",
  HEARD_SEC = "s|a partner heard this recently plays with you now|",
  RUN = "yd/s|the walk's speed on foot|",
  MOUNT = "x|mounted travel is this much faster from level 40|",
})

R("DungeonQuests", DR.Dungeon.QUESTS, {
  CHAIN_MAX = "levels|a quest chain is followed this many quests back|",
  SCAN_CHUNK = "count|quests scanned a frame|",
})

R("Train", DR.Train.K, {
  HIGH_GAIN = "share|a power rank adding this share of a kill or more is high value|",
  CORE_GAIN = "share|a core spell of the tree (no damage share of its own)|",
  KEEP_GAIN = "share|any other wanted spell|",
  ANY_GAIN = "share|a service without a name: the old flat value of a spell|",
  MIN_GAIN = "share|a power rank's floor|",
  FREE_SEC = "s|a skipped trainer this many seconds off the plan's way is a free visit|",
  NEAR_YD = "yd|... or you stand this close to it|",
  FREE_AFTER = "s|... but not right after the skip|",
  SHOW = "count|names on the step line per list|",
  UTIL_GAIN = "share|a utility spell whose price cannot be worked out is kept at this low value|",
  LOW_GAIN = "share|a rule's normal with little leveling value|",
  UTIL_LIFE = "levels|a utility rank is used this many levels|",
  CITY_TRIPS = "count|city trips per level a teleport replaces|ESTIMATE",
  TELEPORT_SEC = "s|a teleport's cast and loading screen|",
  FIGHT_SHARE = "share|a gain's seconds are this share of a level when Nodes is not loaded|",
})

R("Contest", DR.Live.CONTEST_K, {
  MIN_PTS = "points|empty counts only for a camp of this many spawn points or more|",
  COVER = "share|... once this share of them were in plate range|",
  CAVE_REACH = "yd|a spawn within a cave's radius plus this is inside it|",
})

R("Weak", DR.Live.WEAK, {
  PLAYERS = "players|this many players near the camp make it crowded|",
  TAPPED = "mobs|this many wanted mobs others tapped make it crowded|",
  WINDOW = "s|a tapped mob is kept this long|",
  HOLD = "s|crowded for this long counts|",
})

R("RouterDefaults", DR.Router._.DEFAULTS, {
  deathCost = "s|a death's cost when the model has none|ESTIMATE",
  respawn = "s|the respawn wait when the model has none|ESTIMATE",
  pathFactor = "x|a straight line times this is the walk when the model has none|",
  runSpeed = "yd/s|the walk's speed when the model has none|",
  hearthCD = "s|the Hearthstone's cooldown when the game gives none|",
  hearthCast = "s|the Hearthstone's cast when the model has none|",
  logCap = "slots|the quest log's size when the game gives none|",
})

-- The gear model's world constants (#376). tools/gearmath.py is the reference; GearTable reads them for the caps.
R("GearMath", DR.GearMath.K, {
  MOB_HP_SCALE = "x|scales the classic mob health table|classic",
  MOB_DPS_SCALE = "x|scales the classic mob damage|classic",
  MOB_ARMOR_SCALE = "x|scales the classic mob armor|classic",
  ELITE_HP = "x|an elite's health against a normal mob of its level|classic",
  ELITE_DPS = "x|an elite's damage against a normal mob|classic",
  BOSS_HP = "x|a boss's health against a normal mob of its level|ESTIMATE",
  BOSS_DPS = "x|a boss's damage against a normal mob|ESTIMATE",
  LEVELING_PACK_ABOVE = "levels|the pack in a leveling dungeon, above the character|",
  LEVELING_BOSS_ABOVE = "levels|the boss in a leveling dungeon, above the character|",
  DUNGEON60_FROM = "level|at this level the level-60 dungeon targets replace the leveling ones|",
  DUNGEON60_PACK_ABOVE = "levels|the pack in a level-60 dungeon, above the character|",
  DUNGEON60_BOSS_ABOVE = "levels|the boss in a level-60 dungeon, above the character|",
  RAID_BOSS_ABOVE = "levels|a raid boss, above the character|classic",
  USE_RAID = "x|1: the tank and the group hit the raid boss; 0: the dungeon's boss|",
  PACK_SIZE = "mobs|how many elites the tank is holding|ESTIMATE",
  MOB_SWING_S = "s|a mob's swing, for blocks|classic",
  TRAVEL_S = "s|time between two solo mobs|ESTIMATE",
  DEATH_COST_S = "s|a death, corpse run and getting back to full|ESTIMATE",
  DEATH_SAFE = "x|a pull kills past this many healths plus the fight's heal|ESTIMATE",
  DEATH_SPAN = "x|death chance 0.5 (damage over that line)^SPAN: adds and crits, counted once|ESTIMATE",
  FIGHT_HEAL_AT = "x|the fight's heal heals past this share of health; the rest is eaten|ESTIMATE",
  HP_REGEN_BASE = "hp/s|health regained out of combat before spirit|ESTIMATE",
  HP_REGEN_PER_SPI = "hp/s|more out-of-combat health per spirit|ESTIMATE",
  MANA_REGEN_SCALE = "x|scales the class's Classic Spirit mana regen|classic",
  REST_FOOD_SCALE = "x|scales the level's vendor food and drink the leveling rest eats (0: regeneration only)|classic",
  REST_CAST_S = "s|one out-of-combat heal cast in the leveling rest|ESTIMATE",
  REST_SPREAD = "x|a pull's damage, sd over mean: health lost behind a longer drink|ESTIMATE",
  REGEN_PAUSE_S = "s|spirit mana regeneration stops this long after a cast (the five second rule)|classic",
  CAST_REGEN_LOSS = "x|share of spirit regeneration a long fight loses to casting; talents keep some (#378)|ESTIMATE",
  THREAT_SHARE = "x|the tank goal's weight on threat; the rest is staying alive (owner: 0.30)|",
  HEAL_BURST_SHARE = "x|the healer goal's weight on burst healing; the rest is the long fight|ESTIMATE",
  HEAL_HEALTH_POWER = "x|how much a larger health pool lifts the healer goal|ESTIMATE",
  MANA_SOFTNESS = "x|how hard running out of mana cuts damage or healing|ESTIMATE",
  FIGHT_LENGTH_S = "s|a dungeon boss fight the mana must last|ESTIMATE",
  RAID_FIGHT_S = "s|a raid boss fight (USE_RAID at 60)|ESTIMATE",
  TIE_MARGIN = "x|two goals within this fraction are a tie|",
  TIER_MAIN = "x|a stat is main at this fraction of the best value per budget point|",
  TIER_SECONDARY = "x|secondary, below main|",
  TIER_MINOR = "x|minor, below secondary; under it a stat is no use|",
  FASTER_SWING_S = "s|the weight row for the same weapon DPS this much faster|",
  PROC_CHANCE_PER_SPEED = "x|default proc chance per second of weapon speed (about 1.1 a minute)|classic",
  MECHANICAL_SHARE = "x|share of targets a conditional proc treats as mechanical|ESTIMATE",
  AP_PER_DPS = "ap|attack power that adds one weapon DPS|classic",
  HEALTH_PER_STA = "hp|health from one stamina, before a racial|classic",
  MANA_PER_INT = "mana|mana from one intellect, before a racial|classic",
  ARMOR_CONST = "armor|the constant in armor / (armor + const + per-level * level)|classic",
  ARMOR_PER_LEVEL = "armor|added to the armor constant per attacker level|classic",
  DEFENSE_PER_POINT = "%|dodge, parry, block and miss from one defense or weapon skill|classic",
  OFFHAND_MULT = "x|an off-hand swing's damage|classic",
  DW_MISS = "%|extra miss on an off-hand white swing|classic",
  CRIT_BONUS = "x|physical crit extra|classic",
  SPELL_CRIT_BONUS = "x|spell crit extra|classic",
  ARMOR_CAP = "x|physical damage reduction stops here|classic",
  MOB_MISS_BASE = "%|mob miss at equal defense|classic",
  MOB_CRIT_BASE = "%|mob crit at equal defense|classic",
  CRUSH_AT = "skill|crushing blows start at this mob-skill lead over level times 5|classic",
  CRUSH_PER = "%|crushing chance per point of that lead|classic",
  CRUSH_BASE = "%|subtracted from CRUSH_PER times the lead (15% at a 15 point lead)|classic",
  CRUSH_MULT = "x|damage of a crushing blow, as a multiple of a hit|classic",
})

-- #261: the rest of the file locals that decide (Actions, drop chances, gear margin, profession pick, nav rules and events)
R("Actions", DR.Actions.K, {
  GO_YD = "yd|a quest's place farther than this makes Go the first action (a COMPLETE's radius 80 plus 30 of hysteresis)|",
})

R("DropK", DR.DropK, {
  DEFAULT_P = "share|an item's drop chance when nothing is known (the world's, tools/spawndrops.py)|measured",
  PRIOR_N = "kills|that default is worth this many kills in the posterior|",
})

R("LiveGear", DR.Live.GearK, {
  GEAR_THROTTLE = "s|the worn gear is scanned at most this often|",
  TIP_MEMO_SEC = "s|an item tooltip read is kept this long|",
  PROC_SHARE = "share|a weapon proc is worth this share of its DPS score without the model (#753)|",
})

R("ProfPick", DR.ProfPick.K, {
  WANT_BONUS = "points|a profession ticked in the settings adds this to its pair's score (more than any class fit)|",
  ALT_PENALTY = "points|a profession an alt already has takes this off|",
})

R("NavRules", DR.Nav.RulesK, {
  PACE_WINDOW = "s|the rolling XP an hour covers this many active seconds|",
  PRE_SEC = "s|a quest's prerequisites are read again after this|",
  PRE_AHEAD = "steps|the prerequisite guard looks this many steps past the current one|",
})

R("NavEvents", DR.Nav.EventsK, {
  OFFER_AHEAD = "steps|an NPC's offered quests are judged against the route this many steps ahead|",
})

R("DeathK", DR.Death.K, {
  GHOST_SPEED = "yd/s|a ghost's run speed until one is measured|",
  WISP_MIN = "yd/s|a ghost this fast is a night elf's wisp (12.37 measured)|measured",
  PATH = "x|a straight line times this is the walk when the router has no model|",
  HEALER_SEC = "s|talk to the spirit healer and accept|ESTIMATE",
  CORPSE_SEC = "s|accept the resurrect at the corpse|ESTIMATE",
  CORPSE_YD = "yd|the resurrect dialog comes up this close to the corpse|",
  HEALER_YD = "yd|at the spirit healer|",
  DUR_LOSS = "share|the spirit healer's extra durability loss|",
  MOVED_YD = "yd|alive this far from the corpse: the revive moved you (re-plan)|",
  KEEP_SEC = "s|the shown corpse or healer choice changes only when the other is this much cheaper|",
  GY_MERGE_YD = "yd|release spots this close are one graveyard|",
  GY_MAX = "count|graveyards kept per map|",
  REL_WAIT = "s|a ghost that has not jumped in this long was released where it stands|",
  GY_FROM = "spots|death spots kept per graveyard: the places it serves (Death:ServedGraveyard)|",
  CORPSE_KEEP = "s|at a death with no position read, the corpse kept is at most this old (PLAYER_DEAD twice)|",
})

R("ReplanDetect", DR.Replan.DETECT, {
  SEARCH = "items|the local search moves the first this many items|",
  PASSES = "count|passes of the local search|",
  SHOW_SEC = "s|Recalculating shows at least this long|",
  NOTICE_SEC = "s|the tip row line of a notice stays this long|",
  NODIALOG_SEC = "s|standing at an NPC this long with no dialog: it has nothing for you|",
  NODIALOG_YARDS = "yd|... within this of the NPC|",
  SCAN_AHEAD = "steps|steps ahead looked at for an offered quest|",
  RETRY_LEVELS = "levels|a not-offered block is tried again this many levels later|",
  MAX_TRIES = "count|... at most this many times|",
  ABANDON_SEC = "s|an abandon block lifts after this long (or at the next level-up)|",
  EXTEND_LEFT = "steps|extend from the route's tail when this many live steps or fewer are left|",
  SLOW_FACTOR = "x|a COMPLETE step past p80 times this is slow|",
  DIVERGE_GAP = "s|divergences that ask the live router to look again are at least this far apart|",
  SEEN_SEC = "s|a quest on its detail window this recently is never blocked as not offered (#660)|",
  QUICK_LIFT_SEC = "s|a block lifted this soon was a false read: no drop replan, no drop notice (#660)|",
  QUICK_HOLD_SEC = "s|... and no drop advice for that quest this long after (#660)|",
})

R("ReplanFail", DR.Replan.FAIL, {
  RESPAWN_SEC = "s|an escort's NPC is back at its spot this long after the fail|ESTIMATE",
  DROP_AFTER = "count|the fail that drops the quest for the session|",
  CHECK_SEC = "s|the abandon of a failed quest is looked at again this often|",
  SCAN_GAP = "s|the failed-quest scan runs at most this often|",
})

R("LiveHere", DR.Live.HereK, {
  HERE_YD = "yd|a log quest's objective spawning this close is here|",
  HERE_MAX = "count|rows of the Here tile, nearest first|",
  CLUSTER_YD = "yd|spawns this close make an objective's cluster ...|",
  CLUSTER_PAD = "yd|... and you inside its box padded by this are in it|",
  PICK_SEC = "s|a clicked objective holds the arrow this long at most|",
  HUMANOID_YD = "yd|cloth: hostile humanoids this close are nearby|",
})

R("LiveSkillUp", DR.Live.SkillK, {
  NEAR_YD = "yd|nodes and beasts within this are counted for the skill-up rows|",
  RECALC_SEC = "s|the gather and skin info is kept this long ...|",
  MOVE_YD = "yd|... unless you moved this far|",
  MAX_SEC = "s|... and at most this long|",
})

-- The gear review's windows (GearReview.lua). TunablesReg.lua is at its size cap (#390).
R("GearReview", DR.GearReview.K, {
  SOON_LEVELS = "levels|keep, wear at level N: an item this few levels away is soon|",
  ROWS = "count|rows listed, then more|",
  TIP_LEVELS = "levels|a tip for an item required at most this many levels above you|",
  MEM_DAYS = "days|a talent group's worn set stays that spec's gear this long|",
})

-- Where a piece of gear comes from, in seconds (#390). The same numbers as tools/gear_sources.py.
-- TunablesReg.lua is at its size cap, so this table is registered here.
R("GearSrc", DR.GearSrc.K, {
  CLEAR_SEC = "s|an unmeasured dungeon run, the expected runs times this|ESTIMATE",
  KILL_SEC = "s|one world mob, the expected kills times this|ESTIMATE",
  QUEST_SEC = "s|a quest reward, when the route has not priced the trip|ESTIMATE",
  VENDOR_SEC = "s|the walk to a vendor|ESTIMATE",
  AH_SEC = "s|a trip to the auction house|ESTIMATE",
  CRAFT_SEC = "s|making the item once the materials are in the bags|ESTIMATE",
  REP_SEC = "s|a reputation reward whose standing is not met yet|ESTIMATE",
  WIN_SHARE = "share|a dungeon drop's chance times this need roll|ESTIMATE",
  AHEAD = "levels|a source whose required level is past this is out of reach|",
  BEHIND = "levels|a place score ignores a required level this far below you|",
  TIME_VALUE_25 = "copper/min|what a minute is worth at level 25, doubling every 10 levels|",
  TIME_VALUE_MIN = "copper/min|a minute is worth at least this|",
  SKILL_WINDOW = "points|a craft source at most this many skill points away|",
})

-- share/Facts.lua (#268): when the world-facts prompt asks, and how much one string holds.
R("Share", DR.Share.K, {
  every = "s|how long after Upload before the prompt asks again|",
  later = "s|how long Later waits before the prompt asks again|",
  minFacts = "records|new world-fact records before the prompt asks|",
  maxFacts = "facts|world facts in one share string|",
})

-- text/Upload.lua (#456): the play data kept in the saved file for the website's Load from file.
R("Upload", DR.Upload.K, {
  ON = "switch|keep DingRushLog.upload (off: cleared)|",
  PART_RECORDS = "records|a part's records (server: 20,000)|",
  PART_SESSIONS = "sessions|a part's sessions (server: 100)|",
  SLICE = "records|records scrubbed a frame|",
  EVERY = "s|seconds between builds while the log grows|",
  CHECK = "s|how often the log is looked at (read at login)|",
  WAIT = "s|a fight pauses a build: looked at this often|",
  LOGOUT_MAX = "records|the most the logout scrubs (#477)|",
})

-- How many bag tooltips the live gear model reads before it yields (#383). One slice stays under the nav tick.
R("GearLive", DR.GearMath.Live, {
  SCAN_PER = "reads|how many bag tooltips one slice reads|",
})

-- Plan.K and Cost (#295): the doc lines live here so TunablesReg.lua stays under the size cap. The values stay on the tables.
R("Plan", DR.Plan.K, {
  deathLearn = "switch|the deaths a price counts x your solo deaths over the model's expected ones; never a gate (#295)|"
    .. "the gate's plays learn no deaths: in-game only",
  deathPlace = "switch|a death is priced by the way back from the graveyard that serves its place (#295)|"
    .. "the gate's plays know no graveyard: in-game only",
  xpCheck = "switch|a step's expected XP (its checkpoint) and your XP against it, on the NOW card and the step hovers (#463)|",
  killMore = "switch|short of a hand-in's checkpoint asks for the exact kills short, up to HANDIN_KILLS; no ledger needed (#613)|",
})
R("Cost", DR.Replan.COST, {
  CAMP_PULL = "fights|a priced camp gate: the fights with the camp's top mob an accept or hand-in there costs (#295)|ESTIMATE",
  DEATH_PRIOR = "deaths|the learned death factor's prior: this many expected deaths at factor 1 (#295)|ESTIMATE",
  DEATH_F_LO = "x|the learned death factor's lower bound|",
  DEATH_F_HI = "x|the learned death factor's upper bound (the 4 Dec priest: 14 deaths where 0.18 were expected)|",
  DEATH_DECAY = "share|a level-up keeps this much of the death factor's counts|ESTIMATE",
  DEATH_REST = "s|a death priced by its place: the rest after the way back (half health and mana)|ESTIMATE",
  DEATH_SERVE_YD = "yd|a learned graveyard serves a place this close to a death whose ghost it took|",
  DEATH_ONCE = "s|a second PLAYER_DEAD this soon is the same death|",
  DEATH_MEMO_N = "places|the death-by-place memo is dropped past this many places|",
})
R("About", DR.About.K, {
  WEBSITE = "text|the website's address on the About page|",
  ISSUES = "text|the issues page's address on the About page|",
  DISCORD = "text|the Discord invite on the About page; empty hides the line (the owner fills it)|",
})
