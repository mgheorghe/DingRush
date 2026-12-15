-- DingRush: the tunables registry, part 2 of 3 (#261): the cost model, gear, focus, recorder, account and setup
-- constants; same doc format as TunablesReg.lua. Loads after it.
local _, DR = ...
local R = DR.Tunables.Register

-- The cost model and the value core.
R("Model", DR.Model.K, {
  KILL_SHARE = "share|the kill cycle's share of a camp visit's seconds|ESTIMATE",
  GEAR_SHARE = "share|the share of play that is kills: what an upgrade's kill time saved is worth (tools/dungeon_data.py KILL_SHARE)|ESTIMATE",
  GEAR_LEVELS = "levels|the levels an upgrade is worn, until the next one in its slot is expected|ESTIMATE",
  REWARD_P ="share|the chance a dungeon quest's reward upgrade is yours once the quest is done in the run|",
  GREY = "x|a quest whose XP factor at your level is under this is out of a block|",
  LOW_RATIO = "x|quests 10+ levels below pay this share of base|",
  F_LO = "x|every learned factor's lower bound|",
  F_HI = "x|every learned factor's upper bound|",
  E0 = "share|a kind's relative error until it is measured|",
  B_DOWN = "x|rest seconds grow by e^(this x levels above you) per level|",
  B_FIGHT = "x|fight seconds grow by e^(this x levels above you) per level|",
  B_FIGHT_LOW = "x|... the same for a mob below you|",
  EARLY_F = "x|the kill cycle at level 1 over the model's (recorded starts, tools/grind.py early)|measured",
  EARLY_TO = "level|the kill cycle rises from EARLY_F at level 1 to the model's at this level|measured",
  ELITE_DMG = "x|an elite hits this many times harder|",
  ELITE_HP = "x|an elite has this many times the health|",
  FIX_HI = "x|the kill factor's cap (a protection paladin measures 2.4-2.7)|measured",
  FIX_LO = "x|the kill factor's lower bound|",
  FIX_MIN = "count|kills the kill factor needs before it is passed on|",
  GREY_HELP = "x|a trivial (grey) mob's XP counts this much when helping a party|",
  HARD_D = "levels|a mob this many levels above you is hard|",
  HARD_F = "x|a hard mob takes this many times the fight|",
  LEARN_MAX = "count|a factor's measurements count up to this (the mean then moves 1/20 a time)|",
  LOOT = "s|looting a kill|",
  MAX_LEVEL = "level|no XP at the level cap|",
  PARTY_EFF = "share|a party's efficiency|ESTIMATE",
  PD_DOWN = "x|death chance falls by this per level the mob is below you|",
  PD_MAX = "share|the most a death's chance counts|",
  PD_UP = "x|death chance grows by this per level the mob is above you|",
  PD_UP_LOW = "x|... the same below the pet level|",
  PET_LEVEL = "level|a hunter or warlock has a pet from this level|",
  PULL_AOE = "x|each further mob of a pull adds this much of a mob's fight|measured",
  PULL_HI = "mobs|a learned pull size's upper bound|",
  PULL_LEARN_MAX = "count|the pull factor's measurements count up to this|",
  PULL_LO = "mobs|a learned pull size's lower bound|",
  PULL_MAX = "mobs|a pull is 1 to this many mobs|",
  PULL_N0 = "fights|fights the learned pull factor needs to move half way|",
  REF_CLASS = "name|the catalogue's reference class|",
  RUN = "yd/s|the run speed on foot|",
  SD0 = "share|a block's spread when it says none|",
  WALK = "x|the kill model's walk factor over the straight kill, until yours is measured|measured",
})
R("Goal", DR.Model.GOAL, { -- #779
  LEVEL = "level|the goal level the epic mount is wanted at|",
  EPIC = "copper|Forever's Journeyman Riding, the first epic included (900g at Honored, not modelled)|Forever guides, Nov 2026",
  EPIC_PALADIN = "copper|the paladin Charger quest: fees and materials, riding granted|ESTIMATE: ~350g fees, ~650g in all",
  EPIC_WARLOCK = "copper|the warlock Dreadsteed quest: fees and materials, riding granted|ESTIMATE: ~406g fees, ~700g in all",
  FAST_W = "x|fastest to 60: an hour farming the goal's gold at 60 costs this many leveling hours|",
  BALANCED_W = "x|balanced: the same, and the share of the shortfall held from your gold (at most 1)|ESTIMATE",
  GOLD_W = "x|gold at 60: the same|ESTIMATE",
})
R("Hostile", DR.Model.HOSTILE, {
  PVP = "flag|the realm when the setting is not read: 0 PvE, 1 PvP|",
  PVE_HAZ = "1/s|deaths a second flagged by the other side's capital on a PvE realm|ESTIMATE",
  PVP_HAZ = "1/s|deaths a second on the other side's land on a PvP realm|ESTIMATE",
  GAP_F = "x|the hazard grows this much per level the likely players are above you|ESTIMATE",
  GAP_MIN = "x|the level gap's factor at least|",
  GAP_MAX = "x|the level gap's factor at most|",
  FLAG_SEC = "s|the PvP flag stays this long after you leave their ground|",
  CAP_SEC = "s|on their capital's ground at the portal, each way|ESTIMATE",
  CORPSE_F = "x|a corpse run is this times the way's seconds across their land|ESTIMATE",
  SICK_LEVEL = "level|resurrection sickness past this level|",
  SICK_MAX = "s|resurrection sickness at most|",
  SICK_F = "share|the share of the sickness's time lost|",
  RES_SEC = "s|a release and a res|",
  GROUP_SEC = "s|the dungeon group waits or re-forms this long for a death on the way|ESTIMATE",
})
R("Value", DR.Value.K, {
  KAPPA = "share|the share of your earning time a copper costs, in the game|",
  KAPPA_PLAN = "share|the design's (and the planner's) share|",
  D = "x|the discount for later, per ten levels|",
  AVERSE = "share|an aversion's value: this share of pi0|",
  APPETITE = "name|what side progress is worth: only, level, balanced or complete|",
  HURDLE_T_MIN = "s|a plan shorter than this rates as this long|",
  LAM_MIN = "XP/s|the rate of XP at least, before anything is measured|",
  LEVEL_MIN = "min|a level's usual minutes: LEVEL_MIN plus LEVEL_PER times the level|",
  LEVEL_PER = "min|... per level|",
  LREF = "level|the reference level for later|",
  N0_SEC = "s|the prior's weight in a blend, in measured seconds|",
  PACE_FLOOR = "share|the outlook's lambda is at least this share of lambda0|",
  RATE_MIN = "copper/s|copper per second at least|",
  TIME_VALUE_25 = "copper/min|copper per minute of your time at level 25 (doubling every 10 levels)|ESTIMATE",
  TIME_VALUE_MIN = "copper/min|copper per minute at least|",
  XPMAX_DEFAULT = "XP|a level's XP when the client says nothing|",
})

-- Cave entrances and the arrow's redirect (Caves.lua).
R("Caves", DR.Caves.K, {
  MAX_PTS = "count|entrances kept per cave|",
  MERGE_YD = "yd|a crossing this close to a kept entrance is the same entrance|",
  NEAR_TARGET_YD = "yd|the arrow is redirected to an entrance only this close to the target|",
  ENTRANCE_NEAR_YD = "yd|an entrance farther than this from the target belongs to another cave|",
  SEED_NEAR_YD = "yd|a reviewed entrance leads the arrow from this far (on the target's map)|",
  SEED_REACH = "yd|a spot within the cave's reach plus this of its mouth can be inside it (the prices)|",
  SPOT_YD = "yd|a target's spot this close to one of the cave's inside spawns is inside it (the arrow)|",
  ENTER_YD = "yd|the entrance's circle: where you leave it says in or out|",
  LEAVE_YD = "yd|farther than the reach plus this from every entrance: out|",
  WIND = "x|inside a cave the straight line counts this much longer|ESTIMATE",
})

-- The dungeon helper's offer, runs and on-the-way rules (dungeon/*).
R("Dungeon", DR.Dungeon.K, {
  PREF_PARTY = "share|a dungeon you left out counts this much in a party (you grouped anyway), 0 solo|",
  MAX_RUNS = "count|runs of a dungeon counted for the runs left|",
  QUEST_LEFT = "share|the quest XP still open after the first run|",
  AFTER_RUN_SEC = "s|the run line holds the tip row this long after you leave|",
  RUN_GAP_SEC = "s|back inside after this long without the last boss down: a new run|",
  ROLL_SEC = "s|a loot roll is open this long (cancel ends it sooner)|",
  OFFER_OFF_SEC = "s|the dungeon offer stays away this long after a right-click|",
  OFFER_GAIN = "x|a dungeon is offered when it beats the route's XP an hour by this factor|",
  ONWAY_TURNIN_SEC = "s|on the way: a ready turn-in at most this detour off the block's way|",
  ONWAY_ACCEPT_YD = "yd|on the way: a giver this close to the block's way|",
  ONWAY_MAX = "count|on the way: at most this many pickups|",
  ONWAY_LOOK = "steps|route steps after the block looked at|",
})

-- The gear goals' windows and gains (Gear.lua).
R("Gear", DR.Gear.K, {
  BAND = "levels|levels ahead kept in the gear index|",
  SKILL_WINDOW = "points|craft goals at most this many skill points away|",
  UNRANKED_TOP = "rank|an unranked equipped item is replaced only by a pick this high in the ranking|",
  SCORE_GAIN = "x|a goal must beat the equipped item's score by this factor|",
  ERRAND_YD = "yd|the intake or plan vendor takes the arrow this close|",
  ROUTE_NEAR_YD = "yd|a route stop this close to the camp counts as passing it|",
})

-- The navigator's focus rules: near actions, batches, ad-hoc quests (nav/Focus.lua).
R("Focus", DR.Nav.FocusK, {
  STICKY_SECONDS = "s|a focus stays sticky for this long after its last event ...|",
  STICKY_EVENTS = "count|... when it had this many events in that time|",
  FOCUS_MARGIN = "yd|a quest area counts as reached within its radius plus this|",
  NEAR_TURNIN_YD = "yd|a ready turn-in this close becomes the current action|",
  NEAR_ACCEPT_YD = "yd|... and an accept the route uses later|",
  NEAR_DETOUR_SEC = "s|... or a turn-in whose detour from the way costs at most this|",
  NEAR_DETOUR_MAX_YD = "yd|... and only this close ...|",
  NEAR_DETOUR_MAX_SEC = "s|... or this far away in seconds|",
  SAID_AGAIN_SEC = "s|no second chat line on a quest within this|",
  NEAR_HOLD_EXTRA = "yd|a near action stays current within its range plus this|",
  NEAR_DECLINE_SEC = "s|walked away from a near action: not offered again for this long|",
  NEAR_WORK_YD = "yd|working a camp, a lone turn-in waits for a batch unless this close|",
  BATCH_N = "count|... or this many ready turn-ins ...|",
  BATCH_YD = "yd|... within this of it|",
  FOLLOW_AHEAD = "steps|a turn-in whose NPC gives an accept in this many next steps comes first|",
  FOLLOW_YD = "yd|... that accept's NPC within this of the turn-in|",
  WORK_SEC = "s|working a camp: a kill this recent counts|",
  WORK_COMBAT_SEC = "s|working a camp: combat this recent counts|",
  WORK_AHEAD = "steps|working: an open objective among this many next steps|",
  ADHOC_RECENT = "s|ad-hoc focus needs objective progress this recent|",
  ADHOC_STALE = "s|an ad-hoc quest idle this long goes back to the route|",
  ADHOC_VALUE_MIN = "share|an ad-hoc quest earns at least this share of the route's XP/s|",
  ADHOC_SEC_PER_KILL = "s|finding and killing one mob, for the ad-hoc estimate|ESTIMATE",
  ADHOC_GAP_MARGIN = "x|ad-hoc progress windows: at least this x the s to the next credit|",
  GROUND_HOLD_SEC = "s|a quest with progress this recent holds the focus|",
  TURNIN_HOLD = "yd|a turn-in whose NPC is within this holds the step|",
  TURNIN_NEAR = "yd|a batch's turn-in this close comes first|",
  ON_THE_WAY = "x|a turn-in is on the way when the walk via it is at most this x the direct one|",
  MOUNT_EPIC_YD = "yd/s|a seen riding speed this fast is an epic mount|",
  MOUNT_READ_SEC = "s|the riding speed is read again after this|",
  RELOCATE_FAR_YD = "yd|a place this far from you is far when relocating|",
})

-- #263: when the Hearthstone is held back (nav/Hearth.lua, #164), measured on the gate's step layer.
R("Hearth", DR.Nav.HEARTH_HOLD, {
  IGNORES = "count|put off this many times in a stay: no more offers there|",
  SHOWN = "s|an offer shown this long and not cast counts as put off|",
  FEW_MIN = "min|the current objective needs at most this many minutes more: hold|",
  FEW_LEFT = "count|... or this few kills or items with no minutes|",
  GROUP_YARDS = "yd|grouped, a quest stop this close holds it|",
  ASK = "s|a held planned Hearthstone asks for a new line at most this often|",
  STOP_FRAC = "share|a quest stop holds it when nearer than this share of the hearth's saving (was 1)|",
})

-- #263: the quest log's room (live/LogRoom.lua, #161), measured on the gate's step layer.
R("LogRoom", DR.Live.LOG, {
  HANDIN_SEC = "s|full log: a complete quest's hand-in this many seconds of detour away beats a drop|",
  NEAR_SLOTS = "slots|this few free or fewer: a hand-in close by goes before the accept|",
  NEAR_SEC = "s|... when its detour is at most this|",
  SOON_SEC = "s|a quest the route hands in within this many planned seconds is never dropped|",
  SOON_STEPS = "steps|... nor one with a step this few steps ahead|",
  EVERY_SEC = "s|the pick is worked out again at most this often|",
  PRIO = "priority|the make-room arrow's priority (the town stop's)|",
})

-- The profession advisor's costs, AH discounts and tails (prof/*).
R("Craft", DR.Craft.K, {
  AH_CUT = "share|the auction house's cut|",
  EFFORT = "copper|a craft's time cost, so a free green does not beat an orange|ESTIMATE",
  STICKY = "share|keep the current recipe while it is within this share of the best|",
  SHOP_SEC = "s|a shopping trip for mats the bags do not hold|ESTIMATE",
  FAR_SEC = "s|a source with no known spot, or far off the route|ESTIMATE",
  SOON_YD = "yd|a recipe source this close counts as soon for the bag marks|",
  SOON_DETOUR = "s|... or this small a detour from the route ...|",
  SOON_ROUTE_SEC = "s|... reached within this many planned seconds (also the route's own stop)|",
  SOON_QUESTS = "count|the route's own stop: at most this many quests ahead|",
  NEAR_BUY_YD = "yd|buy a recipe here and craft with what you carry, within this|",
  GATHER_PER_POINT = "nodes|nodes per skill point (orange and yellow nodes, a few misses)|ESTIMATE",
  GEAR_TIE = "share|a recipe that fills an empty or weak gear slot: this share off its score, a tiebreak|",
  NAOWH_PRIOR = "share|the Skill-up Plan step wins unless ours is over this share cheaper per point|",
  AH_THIN = "share|the AH price counts this much when its listings are few or unknown|ESTIMATE",
  AH_REALIZE = "share|... and at most this much with enough listings (undercuts, deposits, unsold)|ESTIMATE",
  LISTED_ENOUGH = "count|listings for the full AH price|",
  MARKET_SHARE = "share|the AH takes this share as many of one product as it lists ...|ESTIMATE",
  MARKET_UNKNOWN = "count|... or this many when the listing count is unknown; the rest go to a vendor|ESTIMATE",
  CRAFT_SEC = "s|a craft's cast and clicks, at your time's worth|ESTIMATE",
  YELLOW_GAP = "points|grey minus yellow of most recipes, when the scan knows only grey|",
  TAIL_MAX = "points|points left in a segment that count as its tail|",
  TAIL_MARGIN = "share|another recipe takes the tail when this share cheaper per point|",
  PATTERN_AHEAD = "points|a vendor's pattern the plan uses within this many skill points ahead is priced|",
  PATTERN_MAX = "count|patterns offered at most|",
  HERE_YD = "yd|standing at a recipe source: here|",
  SMALL_DETOUR = "s|a source this small a detour off the route is a small detour (farther: the distance)|",
  GO_PRIO = "priority|a clicked row target's waypoint, like a Here pick: above the town stop and the hunt|",
  GO_ARRIVE_YD = "yd|a clicked target is reached this close: the arrow goes back to the route|",
  GO_SEC = "s|a clicked target holds the arrow this long at most|",
  GO_CHECK_SEC = "s|a clicked recipe is checked as learned at most this often|",
  STATION_YD = "yd|this close to an anvil or a forge you are at one (the row's click)|",
  STATION_RETRY = "s|a station scan that found nothing is tried again after this|",
})

-- #265: priced against played by kind (plan/Kinds.lua): the feeders of the travel, objective and stage factors.
R("PlanKinds", DR.PlanKinds.K, {
  MIN_SEC = "s|a kind needs this much played and priced in one followed stay before it teaches|",
  MIN_LEG = "s|a flight or a boat ride needs this much played and priced before it teaches|",
  MIN_STEP = "s|an objective step needs this much priced before it teaches|",
  CLAMP = "x|one measurement moves a factor by at most this much either way|",
  MOUNT_SHARE = "share|a stay whose walking was mounted this share or more teaches the mounted factor|",
  DOCK_PCT = "map %|a boat ride's ends may lie this far from its link's docks|",
})

-- The recorder's windows and the audit's rules (core/Recorder*.lua).
R("Recorder", DR.Recorder.K, {
  FIGHT_SAMPLE = "s|between health samples in a fight|",
  PLATE_SAMPLE = "s|between nameplate scans for mobs tapped by others|",
  C0_GRACE = "s|the last kill's XP line can arrive this long after combat ends|",
  ATTACKER_RECENT = "s|an older last attacker did not kill you|",
  USE_DEDUP = "s|the same consumable at the same bag count again within this is one use (cu)|",
  GROUP_DEBOUNCE = "s|the party (gp) is read this long after a roster, role, leader or level change|",
  STATS_DEBOUNCE = "s|a stat sheet (cs) is read this long after a gear, talent or level change|",
  BAGS_EVERY = "s|after a bag change the bags are read (bs) this long after, and at most this often|",
  GEARSRC_MAX = "keys|(how, item, source) keys of gx records kept per character; past it the oldest go (#710)|",
  BAGS_RETRY = "s|a bag read waits this long again in combat or when the bags read empty|",
  PET_DEBOUNCE = "s|the pet (pt) is read this long after a summon, level or happiness change|",
  REP_DEBOUNCE = "s|standings are read this long after a faction change (rq)|",
  ADVICE_GONE = "s|advice unseen this long is no longer shown|",
  ADVICE_IGNORE = "s|advice shown this long was long enough to act on (gone sooner: expired)|",
  ADVICE_NEAR = "yd|from the target: followed|",
  ADVICE_PER_MIN = "count|ad records a minute at most|",
  OV_HOLD = "s|the same override (kind, quest) is written once in this time|",
  ROUTER_RECENT = "s|a route arrow this soon after a router switch is the router's|",
  TEXT_MAX = "bytes|advice text kept|",
  REFUSE_MAX = "count|refused advice kept|",
  CRAFT_IDLE = "s|a craft batch is written after this idle time|",
  ECON_QUIET = "s|without a change of that kind: one record for the batch|",
  LOOT_SUM = "s|looted money is summed over this long|",
  LOOT_GRACE = "s|after the loot window closed: still its loot|",
  QUEST_WINDOW = "s|around a turn-in: its reward money|",
  TAXI_WINDOW = "s|after TakeTaxiNode: a loss is the fare|",
  RECIPES_DEBOUNCE = "s|after the last profession list update before the known recipes are read|",
  TALENT_DEBOUNCE = "s|after the last talent change before the build is written (one record for several points)|",
  TALENT_LEVEL = "level|the first level with a talent point: an empty talent read at login from here is tried again (#607)|",
  TALENT_RETRY = "s|between talent reads at login while the client returns none yet (#607)|",
  TALENT_TRIES = "count|talent reads at login tried again at most, K.TALENT_RETRY s apart (#607)|",
  REPAIR_WINDOW = "s|after RepairAllItems: a loss that fits the owed cost is the repair|",
  MAIL_WINDOW = "s|after taking mail money or items: the mail's money|",
  AH_WINDOW = "s|after a post or bid at the auction house|",
  CREDIT_LIFE = "s|a chat money amount waits this long for its money delta|",
  MO_EVERY = "s|between money records|",
  RN_PER_MIN = "count|route records a minute at most|",
  NEXT_STABLE = "s|a next-only change must hold this long before it is written|",
  KEY_MAX = "bytes|a step key's length kept|",
  WHY_MAX = "bytes|a replan reason's length kept|",
  RECENT = "s|a decision or navigator move this recent is the reason|",
  AUDIT_EVERY = "s|active seconds between hourly audits|",
  HOURS_KEEP = "hours|compact hourly summaries kept|",
  PACE_KEEP = "s|active seconds of following the fallback plan rate remembers (then halved)|",
  NOISE_SEC = "s|an audit episode's noise floor: at least this many seconds|",
  NOISE_FRAC = "share|... or this share of the episode, whichever is more|",
  MIN_EPISODE = "s|an episode shorter than this is neutral|",
  EP_GAP = "s|the gap that splits two audit episodes|",
  KILL_LINK = "s|quest progress within this after a kill links to it|",
  SIDE_SEC = "s|an action within this of an on-route time is a side action|",
  GRACE = "s|an action within this of a segment's start still follows the previous one|",
  FOLLOW_SHORT = "s|a segment active at least this long counts as followed|",
  IDLE_GAP = "s|a gap up to this long between records counts as play, not away|",
  VISIT_LINK = "s|a window (AH, bank, craft) this soon before a quest's progress is that quest's|",
  TALK_SEC = "s|a talk's seconds|",
  HANDIN_SEC = "s|a turn-in's seconds|",
  WAIT_MIN = "s|standing at a quest step this long is a wait|",
  BOAT_STEP = "percent|map percent moved in a second while the client says speed 0 is carried|",
  BOAT_TICKS = "s|carried this long before it is a boat leg|",
  BOAT_STILL = "s|without movement that ends the leg|",
  BOAT_MIN = "s|a leg shorter than this is not written|",
  DT_MAX = "s|counted for one tick at most (a freeze is not play)|",
  WINDOW_MAX = "s|a service window may stay open this long without its close event|",
  MAX_OFFERS = "count|offered and refused town items kept|",
})

-- The helper alts' trips, offers and snapshots (Account.lua).
R("Account", DR.Account.K, {
  KEEP = "copper|a helper keeps this back for postage and the next letter|",
  MIN_GOLD = "copper|the least gold worth a trip over|",
  ROUND_SEC = "s|log over to the helper, mail, log back|ESTIMATE",
  ASK_SEC = "s|the main checks the helpers' snapshots this often at most|",
  STALE_DAYS = "days|a part this old is shown as old|",
  BAG_LEVEL = "level|bags from a helper count for a main up to this level|",
  BAG_SLOTS = "slots|slots of a spare bag the client does not tell (the smallest bag)|ESTIMATE",
  NEAR_LEVELS = "levels|the budget's milestone (the mount) counts when it is this many levels ahead or less|",
  MAKE_SEC = "s|to make a helper and walk it to the capital's mailbox|ESTIMATE",
  TRIP_SEC = "s|a selling trip, there and back|ESTIMATE",
  TRIP_ITEMS = "items|items one trip clears|ESTIMATE",
  HORIZON_LEVELS = "levels|the trips a helper spares are counted over this many levels|",
  PAYBACK = "x|the offer is made when it spares at least this many times what it costs to make|",
  OFFER_SEC = "s|the helper's number is worked out this often at most|",
  TAKE_SEC = "s|the inbox queue's timer fallback|",
  RECORD_SEC = "s|a snapshot is written this long after a change (debounce)|",
  RECIPES_MAX = "count|recipes kept in a snapshot|",
  REQ_DAYS = "days|a helper's request counts for this many days|",
})

-- A crafting helper's prices (account/Craft.lua, #484).
R("AccountCraft", DR.Account.CK, {
  CAST_SEC = "s|one craft's cast, on the helper or the main|ESTIMATE",
  BUY_SEC = "s|the main's auction-house visit for an item a helper could make|ESTIMATE",
  AID_N = "count|bandages asked of a helper at a time|",
})

-- The alt switch and its mail and post costs (AltMail.lua).
R("AltMail", DR.AltMail.K, {
  SWITCH_SEC = "s|the alt switch: log over, mail or post a few items, log back (learnt)|ESTIMATE",
  SWITCH_MIN = "s|the learnt switch time's lower bound|",
  SWITCH_MAX = "s|the learnt switch time's upper bound|",
  SWITCH_GAP = "s|a gap longer than this between switches is not one switch|",
  SWITCH_EMA = "share|the learnt switch time moves this share toward each measurement|",
  STALE_DAYS = "days|an alt not seen for this long is ignored|",
  DEPOSIT_2H = "share|the deposit of a 2 hour post, a share of the vendor price|ESTIMATE",
  DURATION = "index|the alt's post duration (1, 2, 3): 1, the shortest, is 2 h|",
  MIN_SAMPLES = "count|sales and returns of an item class before the sell-through changes the value|",
  CACHE_SEC = "s|a list is cached this long|",
  EXPIRY_ROUND = "s|a letter's absolute expiry, rounded to this, is part of its key|",
  SALES_MAX = "count|sales kept|",
})

-- The gathering places and loops (Gather.lua).
R("Gather", DR.Gather.K, {
  danger = "switch|the camp rule at a place, asked in the job's slices|",
  STRIP = "yd|the band along your path whose nodes you take|ESTIMATE",
  OCC = "share|the share of spots that hold a node when you pass|ESTIMATE",
  CELL = "percent|a place's cell (one cell a place)|",
  MIN_SPOTS = "count|a place has at least this many useful spots|",
  NAME_SHARE = "share|a place takes a sub-zone's name when this share of its spots resolve to it|",
  DEDUPE = "percent|spots on one cell of this size are one|",
  STEPS = "steps|route steps ahead read for your path|",
  AREAS = "count|places in the digest|",
  LOOPS = "count|off-path places priced for a loop (the nearest to your path)|",
  NEAR_YD = "yd|a place's size counts against its distance: n x NEAR_YD / (NEAR_YD + yd away)|",
  SOON = "points|a node type this many points away is shown as soon|",
  MAX_SEC = "s|the last gathering position older than this is not used|",
  MOVE_SEC = "s|... younger than this it counts without a distance check|",
  MOVE_YD = "yd|... else it counts when within this of where you stand|",
  READY_GAP = "points|an arrive-ready offer when this close to the skill the next rank needs|",
  TRIP_SEC = "s|a second trip to the profession trainer, in play seconds|measured",
  STOP_YD = "yd|a trainer this close to the plan's stop (outside a capital) is at the stop|",
  LAST_SEC = "s|the last result is given at most this old|",
  PAUSE_EVERY = "count|spots between two pauses of the loop's tour|",
})

-- The hub batch's distances (Loops.lua).
R("Loops", DR.Loops.K, {
  VISIT_YD = "yd|a hub visit: givers and turn-ins this close to the run's first|",
  NEAR_YD = "yd|a loop's home area: a hub this close is the same loop|",
  CAMP_YD = "yd|a field run: objectives this close to the one before|",
  SPOT_YD = "yd|right there: a pick-up, its objectives and its turn-in this close|",
})

-- The auction errand on the plan (Market.lua).
R("Market", DR.Market.K, {
  CITY_STEPS = "steps|a capital counts as on the way within this many plan items ...|",
  CITY_SEC = "s|... and this many seconds of plan time|",
  AH_STOP_SEC = "s|the walk to the auctioneer and the first clicks|ESTIMATE",
  POST_SEC = "s|each item listed|ESTIMATE",
  CITY_PREF_SEC = "s|through a capital anyway, sell in person unless the alt is this much cheaper|",
  SCAN_MS = "ms|the sales job's slice|",
  SOON_SEC = "s|a bag change starts the job this much later|",
  WORLD_SEC = "s|a loading screen starts the job this much later|",
  NAMES = "count|items named in a line, then more|",
})

-- The waits the live price assumes (Waits.lua).
R("Waits", DR.Waits.K, {
  ESCORT_WAIT = "s|an escort's first accept waits this long for its NPC|ESTIMATE",
  ESCORT_K = "count|pseudo-measurements behind the escort prior|",
  NAMED = "switch|the named-target wait in the live price|",
  P_DOWN = "share|the chance a named target is down when you get there|ESTIMATE",
  RARE_RESPAWN = "s|a rare takes this long to respawn without a measured or cMaNGOS value|ESTIMATE",
  FEW_SPAWNS = "count|a named target with this few spawns or fewer is a rare spot|",
  NEAR_YD = "yd|named targets this close respawn in parallel while you go round them|",
  NAMED_CAP = "s|a named target's wait is capped here|",
  NAMED_K = "count|pseudo-measurements behind the named prior when the run logs measured the quest|",
  GROUP_SETTLE = "s|a join or a leave holds this long before the plan looks at it|",
  CONTEST_BACK = "s|a contested camp waits this long on a route planned in the game|",
  CONTEST_MIN = "min|... and the planned minutes it is put back|",
  LEARN_DEATHS = "count|deaths on a quest that make it group content for you|ESTIMATE",
  LEARN_SLOW = "s|... or one death and this many active seconds on it|ESTIMATE",
})

-- The setup list on the NEXT card (Setup.lua).
R("Setup", DR.Setup.K, {
  MAX_LEVEL = "level|a fresh or low character: the setup list shows below this level|",
  ROWS = "count|the NEXT card's setup rows at most|",
  PATTERN_ROWS = "count|of which pattern pickups|",
  NEAR_YD = "yd|an NPC this close to a route stop is on the way|",
  HERE_YD = "yd|standing at it|",
  LOOK = "steps|route steps looked at|",
  FAR_SEC = "s|a leg to another continent (a boat or a flight)|ESTIMATE",
  FLY_YPS = "yd/s|the flight's speed for a leg's time|ESTIMATE",
  CACHE_SEC = "s|the list is cached this long|",
  ARRIVE_YD = "yd|a promoted profession stop: arrived inside this|",
  LEAVE_YD = "yd|... heading again only beyond this|",
  LEARNED_SEC = "s|a profession learned from the list keeps its pane row this long|",
  PRIO = "priority|the promoted item's waypoint: over the town stop, the hunt and the errands|",
  BANK_LEVEL = "level|create a bank alt is suggested from this level|",
  BANK_FREE = "slots|... when it would take something from the bags, or this few slots are free|",
})

-- text/Codec.lua (#458): the play-data export's cap and the DRD2 columns' slice.
R("ReplanHere", DR.Replan.V6.K, {
  ZONE_GIVE_MAX = "count|quests to pick up in the zone you stand in that the stay's line carries (#396)|",
  HANDIN_KILLS = "kills|at a hand-in short of its checkpoint: at most this many kills of a mob in reach, a rule for every class (#613)|",
  HANDIN_YD = "yd|... a mob of a kill step this close to the hand-in (or on the way to it) is in reach (#613)|ESTIMATE",
  PATH_REACH_YD = "yd|a held quest's giver this close is offered on the path; taken only when on the way to a line step (#662)|ESTIMATE",
  DSTAY_RERUN = "runs|a dungeon quest left out of its stay costs its XP and this many second runs of the stay (#787; owner, 13 Dec)|",
  DSTAY_ITEM_SEC = "s|the work of a step that makes a dungeon quest's item outside (key, summon item; #747) before the run (#787)|ESTIMATE",
})
R("ReplanQR", DR.Replan.QR, {
  BASE = "s|the next plan after Questie's checks failed: this x the fails|",
  MAX = "count|failures with the checks that end the episode|",
  GIVEUP = "s|the episode ends this long after it started|",
  WAIT = "s|the first plan waits this long, once, for Questie's start-up (#367)|",
})
R("Text", DR.Text.K, {
  MAX_RECORDS = "records|records in one export: its DRD2 deflates in about the time 6,000 took as DRD1 (WEBSITE.md Sizes)|measured",
  DENSE_SLICE = "records|DRD2 records put in columns a frame by the Data page's job|measured",
})
R("ModelPotion", DR.Model.TOOLS.POTION, { -- #554
  level = "level|potions from this level (Minor Healing Potion: 1)|",
  cd = "s|the potions' shared cooldown (cMaNGOS spell cooldown 120000 ms)|measured",
  use = "share|of the potion cooldowns a leveling fight uses (no recording says)|ESTIMATE",
  buy = "s|buying a stack at a vendor or auction house the plan already passes (never a detour)|ESTIMATE",
  stack = "count|potions bought or mailed at a time|ESTIMATE",
})
R("MarketBuy", DR.Market.BK, {
  GEAR_LEVELS = "levels|a bought piece's gain counts over this many levels of play (#248)|ESTIMATE",
  BUY_SEC = "s|each buyout at the auction house|ESTIMATE",
  SCAN_MS = "ms|the buy candidates job's slice|",
  SOON_SEC = "s|a change starts the candidates job this much later|",
  BAG_SEC = "s|a bag change reads the sets again at most this often|",
  PRICE_SEC = "s|the buy candidates read the prices at least this often|",
  STAGE_PICK_SEC = "s|a quest item the helper mails ahead: its share of the mailbox stop (#483)|ESTIMATE",
  STAGE_SHARE = "share|... and of the helper's log-over, split with the stop's other errands (#483)|ESTIMATE",
  WEAPON_AHEAD = "levels|a weapon the helper buys may need this many levels more than you have (#483)|ESTIMATE",
  STAGE_WAIT = "s|an errand asked this long ago and not mailed: the helper can't fill it, the plan farms (#483)|ESTIMATE",
})

-- The gear model's caster fight (#441); the rest of GearMath is in TunablesReg2.lua.
R("GearMath", DR.GearMath.K, {
  GCD_S = "s|the global cooldown: the least a cast takes of a caster's fight (#441)|classic",
  DOT_SP_SPAN_S = "s|a damage-over-time row with no rank: spell power share is duration over this, at most 1 (#441)|classic",
  SEAL_REF_SPEED_S = "s|a per_speed seal's listed per-hit value is for a weapon of this speed; a hit scales with speed (#558)|assumed",
  PUSHBACK_S = "s|a landed hit pushes a cast back this much, at most the part cast (vmangos Spell.h, #564)|classic",
  PET_HOLD = "x|share of a fight a voidwalker or hunter pet holds the mob; the owner takes the rest (#569, as combat pet_tank)|ESTIMATE",
  ALONE_RANGED_SHARE = "x|share of a fight a hunter with no pet holding shoots while the mob runs in; then melee (#564)|ESTIMATE",
  KIT_2H_DPS = "x|the typical kit's two-hander has this times a one-hander's dps: median uncommon two-handers over one-handers, 1.31 to 1.38 in every 10-level band, data/gear/items.json (#595)|classic",
  ENERGY_PER_S = "s|the rogue gains this much energy a second: 20 every 2 s tick (#604)|classic",
  ENERGY_POOL = "x|a rogue starts each leveling fight with this much energy, regained on the walk and rest (#604)|classic",
  ROOT_AWAY_S = "s|a caster's root (Frost Nova) keeps the mob off this long, once a fight: a cast while rooted, then the slowed walk back (#591)|ESTIMATE",
})

-- Zone tricks (#486): a verified trick's edge in the travel network (travelnet/Tricks.lua).
R("Tricks", DR.TravelNet.TRICK_K, {
  PEN = "s|a trick's edge adds this for the chance it goes wrong (a missed jump, a mob on the way)|ESTIMATE",
})

-- Movement speed modifiers on foot (SpeedMod.lua, #611): the factor and learn level of each ability.
R("SpeedMod", DR.SpeedMod.K, {
  GHOST_WOLF = "x|the shaman's Ghost Wolf run speed factor|Classic tooltip (+40%)",
  GHOST_WOLF_LVL = "level|the level the shaman learns Ghost Wolf|Classic trainer",
  GHOST_WOLF_CAST = "s|the cast to shift into Ghost Wolf, charged to a leg's seconds|Classic tooltip",
  CHEETAH = "x|the hunter's Aspect of the Cheetah factor (gone when hit)|Classic tooltip (+30%)",
  CHEETAH_LVL = "level|the level the hunter learns Aspect of the Cheetah|Classic trainer",
  PACK = "x|the hunter's Aspect of the Pack factor (gone when hit)|Classic tooltip (+30%)",
  PACK_LVL = "level|the level the hunter learns Aspect of the Pack|Classic trainer",
  TRAVEL_FORM = "x|the druid's Travel Form factor (outdoors, out of combat)|Classic tooltip (+40%)",
  TRAVEL_FORM_LVL = "level|the level the druid learns Travel Form|Classic trainer",
  CAT_FORM_LVL = "level|the level the druid learns Cat Form (with Feline Swiftness, a Feral)|Classic trainer",
  FELINE_SWIFTNESS = "x|the Feral druid's Cat Form factor (Feline Swiftness rank 1)|Classic tooltip (+15%)",
})

-- Movement by mode (Move.lua, #623): swim speed, the mount's cast and dismount, Aquatic Form, the break-even.
R("Move", DR.Move.K, {
  RUN = "yd/s|the base run speed when a caller gives none (the travel network's RUN)|Classic base (7.0)",
  SWIM = "yd/s|the base swim speed|cMaNGOS Unit.cpp baseMoveSpeed[MOVE_SWIM] 4.722222",
  MOUNT_CAST = "s|the cast to summon a mount, charged when a land stretch is ridden from on foot|Classic mount spells (3.0 s)",
  DISMOUNT = "s|getting off the mount before water or indoors|ESTIMATE",
  AQUATIC = "x|the druid's Aquatic Form swim speed factor|Classic tooltip (+50%)",
  AQUATIC_LVL = "level|the level the planner assumes the druid has Aquatic Form (its class quest; the live druid asks its spellbook)|Classic class quest",
  AQUATIC_CAST = "s|the shift into Aquatic Form (instant)|Classic tooltip",
  MOUNT_PAY = "x|a land stretch is ridden past this times the break-even yards (cast x foot x mount / (mount - foot))|",
})

-- The replay of recorded legs against the travel network (travelnet/Replay.lua, #611).
R("Replay", DR.TravelNet.ReplayK, {
  TOL_SEC = "s|a recorded leg may differ this much from the network's seconds before the replay flags it|ESTIMATE",
})

-- The travel network for the plan search's imagined states (travelnet/Leg.lua, plan/SearchLeg.lua, #625).
R("TravelLeg", DR.TravelNet.LegK, {
  SIGS = "n|signatures kept at once (each its own graph and prices; past it all are dropped)|ESTIMATE",
  CACHE = "n|prices kept per signature before its cache is emptied|as TravelNet.CACHE_MAX",
})
R("PlanLeg", DR.PlanSearch.LegK, {
  net = "bool|the plan search prices a leg on the travel network (false: the line x PlanSearch.path); gate first (#259)|#625",
})

-- VersionCheck.lua (#652). TunablesReg2.lua is at its size cap.
R("VersionCheck", DR.VersionCheck.K, {
  THROTTLE_SEC = "s|one version message per channel (guild, party, raid) at most this often|",
  LOGIN_SEC = "s|the first version message waits this long after login|",
})

-- The walk grid (#667, walk/Grid.lua): walked yards over DingRush_Data_Walk's coarse cells.
R("Walk", DR.Walk.K, {
  SWIM_F = "x|a swum cell costs this many walked yards a yard (run 7 / swim 4.72 yd/s)|measured (game speeds)",
  MARGIN = "cells|the distance field's box reaches this far past both ends|ESTIMATE",
  MARGIN_F = "share|and this share of the ends' span, whichever is more|ESTIMATE",
  MAX_CELLS = "cells|a box over this is not searched (the straight line stays)|ESTIMATE",
  SNAP = "cells|an end in a blocked cell moves to the nearest open cell this close|ESTIMATE",
  KEEP = "fields|distance fields kept (NOW, NEXT and the arrow's target)|-",
  LIVE_F = "x|walked seconds = grid yards x this / run speed (steering a grid path leaves out)|measured (#669: 52 direct walks, median 1.15)",
  LIVE_SYNC = "cells|a live box up to this is searched in the frame (about 10 ms); past it, in the roads job|ESTIMATE",
  PAUSE_EVERY = "cells|the roads job's field search pauses every this many cells|ESTIMATE",
  MOVE_YD = "yd|a live walk is kept until you move this far (or its field lands)|ESTIMATE",
  WALL_F = "x|the near and here checks take the walk when it is this much longer than the straight line|ESTIMATE",
  SLOTS = "targets|live walks kept (NOW, NEXT, the arrow, near candidates)|-",
  UPHILL_K = "yd/yd|a climbed yard costs this many walked yards more (#670; 0 to 2 even on the recorded walks)|ESTIMATE",
  CLIMB_TAN = "rise/run|a step up steeper than this is a wall (tan of world_grid.SLOPE_MAX, 50 deg)|ESTIMATE",
  SAFE_FALL = "yd|a step down that steep and deeper than this is a wall (no fall damage up to it)|measured (TrinityCore)",
  TILES_KEEP = "tiles|decoded tiles kept (about 16 KB each) before they are all dropped|-",
  LEGS = "0/1|1: the router's walks are priced by the grid's A* (Roads.Walk how=terrain); 0 until the gate says EVEN/GAINS|-",
  LEG_F = "x|a leg's grid yards to the walked ones (world_maps.py compare --k 4, 183 recorded walks: x1.34)|measured",
  MAX_EXPAND = "cells|a leg's A* gives up past this many closed cells (the road and the straight line stay)|ESTIMATE",
  H_W = "x|the leg A*'s heuristic weight: ties broken toward the goal, a price at most this much over|ESTIMATE",
  LEG_CACHE = "legs|legs kept per cell pair before the cache is dropped|-",
})

-- Stream.lua, StreamTest.lua (#504): Go live.
R("Stream", DR.Stream.K, {
  EVERY = "s|one status line to the chat log this often while Go live is on|#504",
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

-- #691: TunablesReg2 is at the size cap; Register merges these docs into GearMath.
R("GearMath", DR.GearMath.K, {
  USE_SITUATIONAL = "x|a Use effect counts this share of its cooldown average (not always pressed at the best moment)|ESTIMATE",
  MOUNT_SHARE = "x|share of leveling time spent mounted, which a mounted-speed item shortens|ESTIMATE",
  STRUCK_OFF_TANK = "x|in a group, a healer's or damage dealer's share of one mob's swings, for when-struck procs (#775)|ESTIMATE",
  BLOCK_SHARE = "x|share of the swings a shield tank blocks, for the stat-table score of an on-block proc (#775)|ESTIMATE",
})
-- #678: the risk price follow-ups of #657 (each gated with priceRisk off)
R("Cost", DR.Replan.COST, {
  PD_RANGE = "switch|a mob's p(death) is the mean over its level range, not its middle's (#678)|",
  CAMP_SPEC = "switch|a camp's price (and the world's camp pull) is x your spec's risk (#678)|",
})
R("Hunt", DR.Replan.HUNT, {
  FARM_RISK = "switch|a staged item's farm also costs its kills' expected deaths (#678)|",
})
R("UIBigItem", DR.UI.BigItemK, {
  SIZE = "px|the big quest item button's side (#740)|",
  NEAR_YD = "yd|it glows this close to the use action's place|",
  SHOW_YD = "yd|a log quest that is not NOW shows its quest item buttons this close to its use place|",
})
R("Place", DR.Place.K, {
  LEARN_SEC = "s|an objective that advances this soon after a quest item's use learns its place (#740)|",
  MERGE_YD = "yd|learned places this close are one|",
  MAX_PTS = "count|learned places kept per objective|",
})
