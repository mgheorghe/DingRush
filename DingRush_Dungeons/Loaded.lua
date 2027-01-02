-- DingRush_Dungeons: the module's tunables (#261), registered when it loads (#1116); the last file of its TOC.
local DR = DingRush
local D = DR.Dungeon
local R = DR.Tunables.Register

-- Pos.lua: the position estimate inside an instance (#847)
R("DungeonPos", D.Pos.K, {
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
  GUESS_DRIFT = "share|the same on the way to a guessed boss, the nearest living one when the list has none left to name (#1462): twice the route's, it was right in 4 of 6 kills|ESTIMATE",
  ROUTE_MAX = "yd|the route is followed only while the radius is below this; wider, the radius grows with every yard run (#880)|ESTIMATE",
  DOOR_YD = "yd|a sub-zone change between two rooms of the floor plan is a fix this near their door (#1004)|ESTIMATE",
  DOOR_SEC = "s|the map footer says which door you just came through for this long after it (#1004)|-",
  JUMPS = "records|how far each pull, kill or door fix moved the estimate: the last this many kept per map in DingRushDB.dpos[map].jumps (#1088)|-",
  NPC_YD = "yd|an NPC you talk to inside (gossip, quest, merchant) is a fix this near its spawn (#1092)|ESTIMATE",
  LOOT_YD = "yd|a corpse you loot lay this near its mob's spawn (#1092)|ESTIMATE",
  WATER_YD = "yd|starting or stopping to swim is a fix this near the water's edge on your leg (#1092)|ESTIMATE",
  WATER_WIN = "yd|the water's edge is looked for this far along the leg, before and after the estimate (#1092)|ESTIMATE",
  WATER_STEP = "yd|the leg is sampled this often for water (#1092)|-",
  NAV_SEC = "s|the navigation probe reads the game's waypoint distance this long after tracking a dungeon quest, and again after three times this (#1089)|-",
  TURN_FRAMES = "frames|the turn probe stops after this many frames with a turn or a turn input, outdoors (#1089)|-",
  TURN_IDLE_SEC = "s|with no turning event open the turn probe reads the facing this often (#1089)|-",
  RESTORE_SEC = "s|after a /reload inside, the last estimate is restored when younger than this|-",
  OUT_SEC = "s|the open-world position recorded before a load screen picks the entrance when younger than this|-",
})

-- PosTrace.lua: the trace of a dungeon run (#1375)
if D.Pos.Trace then
  R("DungeonTrace", D.Pos.Trace.K, {
    SEC = "s|the estimate is written this often while you move|-",
    MAX = "records|a run's trace stops at this many (its size on disk)|-",
    RUNS = "runs|the last this many traces are kept, all dungeons together|-",
    JOIN_SEC = "s|back in the same instance map within this long, the trace goes on (a wipe, a reload)|-",
  })
end

-- MapRun.lua: the words under the dungeon map (#902, #1019); sizes in pixels
R("DungeonRun", D.RUN, {
  SHOW = "rows|the next bosses listed under the map: the next-step line and the quieter rows after it|owner decision (#1019)",
  ROW_H = "px|a small line's height (the wrap estimate when the game cannot measure)|-",
  LOOT_SEC = "s|a boss's upgrade check is kept this long between redraws|-",
  NEXT_H = "px|the next-step line's height|-", CHAR_W = "px|a small letter's width in the wrap estimate|-",
  NEXT_CW = "px|a letter's width on the next-step line in the wrap estimate|-",
  GAP = "px|the space between the map and the text|-", TOP = "px|the title row above the map|-",
  PAD_B = "px|the space under the text, clear of the corner grip|-", MORE_W = "px|the More button's width|-",
  LINK_YD = "yd|a plan stairs or ramp mark this near a level change names it (\"down the stairs\")|-",
  ROOM_YD = "yd|a raid boss this near a room's label is listed with that room (#1557)|-",
})

-- Plan.lua: the floor plan's styles (#998); alphas 0..1, widths and sizes in pixels
R("DungeonPlan", D.PLAN, {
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
  LINK_B = "0-1|... blue|owner taste", LINK_A = "alpha|a stairs or ramp mark of your level (0: none)|owner decision (#1256)",
  LINK_OTHER_A = "alpha|a stairs or ramp mark between two other levels, grey (0: none)|owner decision (#1256)",
  LINK_W = "px|the mark's stroke width|owner taste", LINK_SIZE = "px|the mark's chevron width|owner taste",
  DOOR_A = "alpha|a doorway dot on your level (0: none)|owner decision (#1256)", DOOR_SIZE = "px|the doorway dot's size|owner taste",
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
  MASK_PX = "px|... the grid cell the cut files your level's and the next one's floor in (speed only)|",
  OCC_Z = "yd|... a part of a level this much higher at a spot of the picture hides the same level's outline there|",
  EDGE_STEPS = "halvings|... the search for where a cut line meets the cover's edge (4: within 1/4 px)|",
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
  LAND_DZ = "yd|open ground counts as your level when the nearest floor there is this far over or under you (#1557)|-",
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

-- MapRoute.lua: the route's dots and chevrons (#1003); sizes in pixels at zoom 1
R("DungeonRoute", D.ROUTE, {
  CHEVRON = "dots|every this many dots of the next leg one is a chevron pointing the way|owner taste",
  ARROW_SIZE = "px|the route chevron's size|owner taste",
  OTHER_A = "x|a route dot on another plan level than yours: its alpha times this|owner taste",
  MARCH = "px/s|the dots march toward the goal this fast (0: still)|owner taste",
  MAX = "pieces|path pieces recorded at most|", MAX_DOTS = "dots|route dots drawn at most|",
  MAX_ARROWS = "chevrons|route chevrons drawn at most|",
})

-- PosFight.lua: fights as landmarks for the position estimate (#1091)
R("DungeonFight", D.Pos.Fight.K, {
  OUT = "share|of a yard run outside a fight that is progress along the route, until PACE_MIN samples are learned|ESTIMATE",
  IN = "share|of a yard run in a fight that is progress along the route, until PACE_MIN samples are learned|ESTIMATE",
  OUT_LO = "share|the learned outside factor is never below this|-", OUT_HI = "share|nor above this|-",
  IN_LO = "share|the learned in-fight factor is never below this|-", IN_HI = "share|nor above this|-",
  PACE_MIN = "samples|the learned factors are used from this many pairs of true fixes on|-",
  RUN_MIN = "yd|a pair of fixes with less running than this between them teaches nothing|-",
  RATIO_LO = "share|a pair whose route is under this share of the yards run teaches nothing (a detour, a run back)|ESTIMATE",
  RATIO_HI = "share|nor one whose route is over this share of them (a wrong fix, a ride)|ESTIMATE",
  PACK_YD = "yd|spawn points this near a neighbour are one pack|ESTIMATE",
  PACK_MAX = "yd|a group of spawns wider than this is a crowd and no landmark|ESTIMATE",
  PACK_OFF = "yd|a pack this near the leg can be the one a fight starts at|ESTIMATE",
  PULL_BACK = "yd|at a fight's start you stand this far before its pack|ESTIMATE",
  SNAP_MIN = "yd|a fight's start slides the estimate to a pack at least this far away along the leg, when the estimate's radius is smaller|ESTIMATE",
  SNAP_MAX = "yd|and never to one further than this|ESTIMATE",
  FIGHT_YD = "yd|the estimate's radius after a fight's start named its pack|ESTIMATE",
})

-- PosRoom.lua: the room the game names holds the position estimate (#1098)
if D.Pos.Room then
  R("DungeonRoom", D.Pos.Room.K, {
    PAD = "yd|a room's boxes are grown by this when the leg's stretch through it is cut out|ESTIMATE",
    STEP = "yd|the leg is sampled this often for the room|-",
    ROOM_YD = "yd|the estimate's radius at the leg's way into the room you entered|ESTIMATE",
  })
end

-- MiniRoute.lua: the route to the next boss on the minimap (#1088); sizes in minimap pixels
R("DungeonMini", D.Mini.K, {
  TICK = "s|the dots are placed this often while you move|-", IDLE = "s|and this often while nothing moves|-",
  PATH = "s|the dungeon and the card's next boss are read this often|-",
  GAP = "px|the gap between two dots|owner taste", DOT = "px|a dot's size|owner taste",
  CHEVRON = "dots|every this many dots, counted from the boss, one is a chevron pointing the way|owner taste",
  ARROW = "px|a chevron's size|owner taste", RING = "px|the ring at the next boss|owner taste",
  EDGE = "share|dots show up to this share of the minimap's half width|-",
  NEAR = "px|no dot this near the centre: your arrow stays free|owner taste",
  MAX = "dots|dots and chevrons of one walk drawn at most (a big minimap draws many)|-",
  LEVEL_YD = "yd|a dot this far above or below you is on another level: fainter|ESTIMATE",
  OTHER_A = "x|a dot on another level: its alpha times this|owner taste",
  SURE_YD = "yd|an estimate within this draws the line at full strength|ESTIMATE",
  WIDE_YD = "yd|an estimate this wide draws it at WIDE_A; between the two it fades|ESTIMATE",
  WIDE_A = "alpha|the line for a wide estimate|owner taste",
  LATER_A = "x|the grey line to a later boss, when the next has no known place: its alpha times this|owner taste",
  LEAD = "s|between two ticks of the estimate your speed carries the line on for at most this long|-",
  BIG = "x|the big dungeon minimap is the game's minimap scaled by this (#1096)|owner taste",
  BIG_X = "px|the big minimap's right edge stands this far from the screen's|owner taste",
  BIG_Y = "px|and its top this far from the screen's top|owner taste",
  BIG_BOSSES = "bosses|numbered rings on the big minimap at most|-",
  BIG_LEGS = "legs|the walks to this many later bosses are drawn in grey on the big minimap|owner taste",
  BIG_RING = "px|a boss's numbered ring on the big minimap|owner taste",
  BIG_STEPS = "marks|level-change marks on the big minimap at most|-",
  BIG_BTN = "px|the + / - button at the minimap's corner|owner taste",
  ZOOM_SEC = "s|the minimap's zoom is looked at this often, and changes one level at a time (#1095)|-",
  ZOOM_OUT = "share|zoom out when the next turn or the boss is past this share of the view|owner taste",
  ZOOM_IN = "share|a closer level fits when the next turn is within this share of its view|owner taste",
  ZOOM_CALM = "s|zoom in only once the closer level has fit for this long (the owner: it changed too often, #1102)|owner decision (#1102)",
  ZOOM_MIN_YD = "yd|never zoom in to a view radius under this|owner decision (#1102)",
  ZOOM_TURN = "deg|the way has turned when its heading left the first one by this much|-",
  ZOOM_NEAR = "yd|a corner nearer than this is behind you: the next one counts|-",
  ZOOM_MARGIN = "yd|this much past the next turn should still be in view|owner taste",
  ZOOM_HAND_SEC = "s|after you change the zoom by hand it is left alone this long|owner taste",
  ZOOM_RATIO = "x|the next level in shows this share of the view, when it was never seen and the old tables do not know|ESTIMATE",
  STRIP_SEC = "s|the words under the minimap are read again this often (#1094)|-",
  STRIP_Y = "px|the strip of words sits this far under the minimap until it is dragged (#1094)|owner taste",
  STRIP_W = "px|the strip is this much wider than the minimap (#1094)|owner taste",
  RIM = "px|the wedge on the rim where the route leaves the minimap's view (#1093)|owner taste",
  WHEEL_YD = "yd|Alt + one notch of the wheel over the minimap slides your place this far along the route (#1090)|owner taste",
  DRAG_MIN = "px|an Alt-drag of the dotted line shorter than this is a click and moves nothing (#1090)|-",
})

-- MapArt.lua: the you-marker (#1003)
R("DungeonMarks", D.ART_MARK, {
  YOU_TIGHT = "yd|an estimate wider than this gets a soft disc behind your dot|owner decision (#1003)",
  YOU_DOT = "px|the you-dot's size|owner taste", YOU_RING = "px|the ring round the you-dot|owner taste",
  YOU_DISC = "px|a wide estimate's soft disc at most|owner decision (#1003)",
  YOU_DISC_A = "alpha|the soft disc|owner taste",
})

-- PaintView.lua: the game's painted map of a dungeon's floor (#1259)
R("DungeonPaint", D.PAINT, {
  TINT = "0-1|the painting's colour times this (dark: the route and the marks stay loudest)|owner taste",
  SUB = "sublevel|the painting's BACKGROUND draw sublevel|-", SEAM = "px|tiles overlap by this, so no seam shows|-",
  GAP = "yd|the route's stretch on a floor does not end where it leaves it for less than this|ESTIMATE",
  PAD = "yd|room left round a floor picked by hand|owner taste",
  PX = "px|window pixels per picture pixel at most while the map follows you (past it the picture is a blur)|owner taste",
})

-- Raid.lua: the open raids (#1557)
R("DungeonRaid", D.RAID, { WORD = "letters|a shorter word of a fight's name names no boss|-" })

-- PlanGround.lua: the terrain picture under an outdoor dungeon's plan (#1068)
R("DungeonGround", D.GROUND, {
  ALPHA = "alpha|the ground picture|owner taste", TINT = "0-1|the ground picture's colour times this (dark)|owner taste",
  LAND_ALPHA = "share|the picture's alpha on open ground with no drawn floor (#1557)|-",
  LAND_TINT = "share|the picture's brightness there|-",
  SUB = "sublevel|the picture's BACKGROUND draw sublevel (under the plan's fills)|-",
  SEAM = "px|tiles overlap by this, so no seam shows|-",
  FILL_K = "x|the floor fill's alpha times this over a ground picture|owner taste",
  TONE_R = "0-1|the floor fill's colour over a ground picture, red (light: the floor reads lighter)|owner taste",
  TONE_G = "0-1|... green|owner taste", TONE_B = "0-1|... blue|owner taste",
})

-- MapGuide.lua: the stairs marks on the next leg (#1003)
R("DungeonGuide", D.GUIDE, {
  CLIMB_DZ = "yd|a stairs mark where the route climbs or drops this much...|owner decision (#1003)",
  CLIMB_D = "yd|...within this many yards of path|owner decision (#1003)",
  STEP_GAP = "yd|no second mark the same way within this of the last|-",
  ROOM_R = "yd|a climb's far end names the room within this|-", LABELS = "labels|stairs labels in view at most|owner decision (#1003)",
  LEVEL_CHARS = "bytes|a plan level's name on the level button is cut to this, with an ellipsis|fits the 130 px button (#1031)",
})
D.mapModule = true -- D.LoadMap (dungeon/Module.lua) reads it
