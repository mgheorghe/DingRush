-- DingRush: the tunables registry's fifth part (#261, #799): the live plan's (Plan.K, route/plan/Core.lua), moved out of
-- TunablesReg.lua at its size cap; same doc format as TunablesReg.lua.
local DR = DingRush
local R = DR.Tunables.Register

-- The live plan (route/plan/Core.lua): rules of a stay, the fold-in, hysteresis (also set in play with /dr plan set).
R("Plan", DR.Plan.K, {
  minHandins = "hand-ins|a visit of this many hand-ins or more is a stay|",
  guard = "s|play in a stay without XP or objective progress (#654) before moving on to the next stay|",
  exhaust = "switch|a stay reached with none of its planned hand-ins open moves on|",
  awayBack = "switch|off the stay's land with no ride back, the Hearthstone back for its open quests is priced against going on (#1501)|gate, played (#1501)",
  backStay = "switch|a stay left by level comes back in its zone when its open hand-ins pay|",
  holdRoots = "switch|on an Atlas plan the hold lets the chain roots of a stay's hand-ins through|",
  itemBonus = "switch|the hold lets through a quest of no stay that an item started|",
  catchNext = "switch|a stay's grinds top up to the next stay's enter level, not its leave level|",
  carryLog = "switch|an Atlas plan lets a log quest of a stay behind you through|",
  carryMaps = "switch|any plan lets a log quest through when what is left is on the stay's map|",
  offerAhead = "switch|a log quest of a later stay whose rest is on this stay's map is let through|",
  inLogLevel = "switch|a quest of your log is judged by its mobs' level like any other|",
  placeGate = "switch|an object in a camp of mobs 3+ above you holds its quest (a ban, not a price)|",
  placePeople = "switch|the same hold for a giver or finisher who is a person standing in a camp|",
  priceHard = "switch|a planned quest whose mobs are past G2 pays its deaths by level, not a ban or a wait (#295)|",
  priceRed = "switch|a planned kill quest past your level + RED pays its deaths by level, not a ban (#295)|",
  priceElite = "switch|a planned quest whose elite's p(death) is past G7 pays its deaths, not a ban (#295)|",
  priceRisk = "switch|a planned quest whose expected deaths are past G3 pays them, not a ban (#295)|",
  grindBid = "switch|a route plan's bid for XP past a milestone is its next grind's seconds an XP, not the rest's mean (#728)|",
  pricePlace = "switch|a planned quest whose object stands in a camp pays CAMP_PULL fights there, not a ban (#295)|",
  priceDeath = "switch|a planned quest you died on solo pays at least that many deaths again, not a ban (#295)|",
  dungeons = "switch|the plan offers a dungeon run where it pays (your dungeon setting)|",
  dungeonGain = "x|a dungeon run is offered when its XP an hour beats the stay's by this factor|",
  dungeonSec = "switch|a dungeon run is offered when it brings 60 sooner by any seconds|",
  gatherCurve = "switch|gathering on the curve: a learned gathering profession is planned|",
  craftCurve = "switch|a crafting goal's skill-ups, ranks and hours to its target are in the plan|#482",
  dropByPrice = "switch|a line may leave a quest of the stay when its price says so (off: the whole stage)|measured",
  dropFrom = "level|dropByPrice acts from this level on (#1503)|",
  dropGrind = "switch|dropByPrice counts an XP at no less than grinding it takes at your level (#1503)|",
  foldIn = "switch|off-plan quests of your log are folded in where they pay|",
  foldDone = "switch|a complete off-plan quest whose turn-in is on the way is folded in at any rung|measured",
  foldSide = "switch|an off-plan quest is folded in when every place of it is on the way (owner's decision)|measured",
  liftDone = "switch|a complete off-plan log quest is an optional hand-in at any distance, priced by its XP|measured",
  liftWorth = "x|the hand-in's XP over the pass must pay the walk there and back at the level's rate|measured",
  liftChain = "switch|its follow-ups in the line's area ride along as an optional chain|",
  liftBid = "switch|the hand-in's gain is priced at the bid for XP, not the level's usual rate|",
  farOpt = "switch|a stay's quest far from you and the rest of the line is optional: walked when its XP pays the trip|",
  farYd = "yd|a stay quest's places all this far from you and the rest of the line make it far|",
  holdLater = "switch|a turn-in the plan does at a later stay is held|measured",
  gateSec = "switch|the slow and grey gates hold a quest whose seconds are over its worth at the ask|",
  ledger = "switch|the grind ledger: a stay's XP need at played rates, paid by top-ups, then one catch-up block|",
  topUp = "switch|extra kills on the line's own kill steps first|",
  topUpLeave = "switch|a stay with its work done leaves short when later top-ups can carry the rest|",
  leaveSec = "switch|the camp's leave offer in seconds: the rest of the visit costs more than its XP at the ask|",
  farRebuild = "switch|far off the plan, it is repaired from here once a cause|measured",
  farLv = "levels|far off the plan: this many levels above where it has you|",
  farDrift = "s|far off the plan: this many seconds behind schedule|",
  repair = "switch|a drifted plan is repaired in the background and adopted by the switching rule|",
  marginSec = "s|the switching rule's base margin|",
  wins = "of 16|the repaired plan must win this many of the 16 paired draws|",
  coolDown = "s|no adoption for this many active seconds after one|",
  reroute = "calm/normal/eager|the re-routing setting: the margin x 2, x 1, x 0.5|",
  swapFavSec = "s|a favourite zone wins a tie within this many seconds|",
  tools = "switch|price the tools' paybacks (the Plan page's lines)|",
  toolMargin = "x|a tool is in the plan when its payback beats the margin times this|",
  goldNodes = "switch|node builders, market and gear buys and moves price copper at the plan's price of gold|",
  goldCraft = "switch|the crafting advisor and the skill pricers price copper at the plan's price of gold|",
  goldOffers = "switch|gathering and fishing loot is priced at the plan's price of gold|",
  goldBuys = "switch|training fees and the death advice's repair are priced at the plan's price of gold|",
  goldRoom = "switch|the bag room's destroy price is at the plan's price of gold|",
  xpRouter = "switch|the live router's XP rate is 1 over the plan's bid, not the level's usual rate|",
  xpSide = "switch|the gates' XP rate is 1 over the ask, the gathering offers' 1 over the bid, not the line's|",
  xpBuff = "switch|XP food's rate before your pace is measured is 1 over the bid|",
  hurdleBid = "switch|with a plan, the node builders' hurdle is 1 over the bid for XP|",
  offerSec = "switch|an offer in reach costs its work and detour seconds, no ratio of the route's rate|",
  wasteLedger = "switch|the waste offer on the quest ledger's verdict|",
  focusLedger = "switch|a quest the route does not have takes the focus unless the ledger fails it|",
  adhocKills = "switch|ad-hoc focus counts kill XP, the kill cycle, shared mobs, the grind's price|",
  untilQuestW = "x|a due grind's until camp on the mob of a zone log quest the plan does not hold: the quest's reward, by the share of its hunt on that mob, x this counts as XP the camp brings closer (it lowers the camp's seconds an XP, at most halves them); also the line's camps are offered with these log quests' camps, named by their quests (0: kill XP only, #799)|ESTIMATE",
  behindDrift = "switch|Behind plan on the arrival's drift, held hand-ins counted|",
  dungeonListSec = "switch|the dungeon list's pick and tip by the seconds to 60 a run saves|",
  foodSec = "switch|XP food is eaten when its XP times the bid beats its setup seconds|",
  learnKinds = "switch|an Atlas plan's re-time multiplies travel and fixed seconds by your learned factors|",
  pace = "x|played over priced before anything is measured|measured",
  guardTravel = "s|a stay's guard waits this long for you to reach its zone|",
  exhaustLevels = "levels|exhaust: a stay with none of its hand-ins open at your level, or once you are this many levels higher|",
  overSea = "switch|a stay on another continent: the fallback's camps are on its map and its neighbours|",
  takeAhead = "switch|a stay takes its hand-ins whose accept the route does in another stay|",
  fallbackLo = "levels|the fallback's camps: mobs from this many levels below you ...|",
  fallbackHi = "levels|... to this many above|",
  grindRisk = "switch|the fallback's camp and a route grind above its levels pay their kills' deaths (Model.Grind's p, #736)|",
  grindLeg = "x|a due route grind is played at the plan's camp or the best near camp for the same XP, the cheaper with its legs in and on to the line's next step, the leg on at this weight (0: only a route grind above the fallback's levels moves, #736)|",
  grindEarly = "x|a route grind not due yet is played now when the line in hand is about to leave its camp and now (detour and kills) beats both later options for the same XP: the plan's camp after its hand-ins, with the return trip at this weight, and the best near camp (0: never early, #736)|",
  grindInLine = "switch|the stay's next route grind is offered to the stage search as until items, one per camp (the plan's, the line's own, the best near its exit), each sized by the XP the line has there; the search picks its time and place and the due grind is no longer played ahead of the line (0: as before, #736 E4)|",
  campSpawns = "spawns|a camp: one hostile NPC with this many spawns on one map|",
  neighbourYd = "yd|a zone's neighbours: maps whose bounds come this close|",
  paceLo = "x|the pace's band: lower bound|measured",
  paceHi = "x|the pace's band: upper bound|measured",
  paceN0 = "stays|finished stays it takes for the measured pace to move half way|",
  fStep = "x|the headline's kill factor moves at most this much a played minute|",
  paceMinSec = "s|a finished stay counts for the pace when it was played this long|",
  logMax = "entries|entries kept in the plan's log|",
  dungeonEvery = "s|a dungeon run is priced again at most this often, or at a new stay or level|",
  killShare = "share|the ledger counts the line's XP as this share (played over priced)|measured",
  topUpStep = "kills|a top-up adds at most this many kills on one step|",
  source = "name|where the plan comes from: atlas (DingRush_Atlas) or route (the route's stays)|",
  atlasPace = "x|played over an Atlas plan's seconds before anything is measured|",
  reserves = "switch|the reserve list (quests of no stay near you) tops up when a stay ends short|",
  catchUp = "switch|the catch-up recipe: kills at a camp the line crosses, when the stay ends short|",
  collectAhead = "switch|take the next stay's accepts whose giver the line passes, when that saves a trip back|",
  shortLv = "levels|the stay ends short: its content brings you this much of a level or more under its leave level|",
  driftD1 = "s|the drift ladder's rung D1: this many seconds behind the schedule|",
  driftD2 = "s|rung D2: this many seconds behind|",
  driftD3 = "s|rung D3: this many seconds behind, or off the stay (awayLv, levelsD3)|",
  awayLv = "levels|rung D3: levels gained off the stay's map over its enter level with none of it done|",
  levelsD3 = "levels|rung D3: levels over the stay's enter level with none of it done|",
  horizon = "stages|the repair's free stages (the next 6 to 10)|",
  kindErr = "share|the switching rule's e_k when the plan carries no measured error of the kind|",
  backoff = "s|a repair that changes nothing waits this long before the next, doubling to backoffMax|",
  backoffMax = "s|the longest wait between repairs|",
  sliceMs = "ms|a repair yields after this many ms of work|",
  pinZones = "zones|the zones of the stays ahead whose pins are priced|",
  swap = "switch|the zone swap's job, the Plan page's zone lines and /dr swap|",
  swapApply = "switch|a chosen swap is applied to the plan|",
  swapStays = "stays|the swap offers this many stays ahead|",
  swapWindow = "stages|the re-flow's free stages after the swapped stay|",
  swapWidth = "states|the re-flow's beam|",
  swapEvals = "plans|plans one re-flow prices at most|",
})

-- The mount trinket swap (gear/MountSwap.lua, #820): a pending restore's retries out of combat.
R("MountSwap", DR.MountSwap.K, {
  retrySec = "s|a restore not yet done tries again after this long (with no event)|",
  retries = "tries|timer retries per restore (events, and each combat end, try again too)|",
})

-- Profession mode (prof/ProfMode.lua, #821): /dr profession's node-to-node loop.
R("ProfMode", DR.ProfMode.K, {
  CELL = "percent|a place is the spots on one cell of this size|",
  OCC = "share|the share of spots that hold a node when you come, before the learned empties and gathers|ESTIMATE",
  OCC_MIN = "share|the least a spot found empty often still counts|ESTIMATE",
  WORK_SEC = "s|the cast and the loot of one node|ESTIMATE",
  DANGER_SEC = "s|the price of a place with a camp 3+ above you, per loop|ESTIMATE",
  SWITCH = "x|the loop you are on keeps going until another place's rate beats it by this factor|",
  HOLD_SEC = "s|the node the arrow points at keeps it against one this much closer|",
  TOUR_MAX = "spots|spots of a place in its priced loop|",
  CAP = "skill|the skill the mode ends at|",
  PRIO = "prio|the mode's line and arrow priority (a level-route node is 60)|",
})
-- ... skinning's beast-to-beast loop (prof/ProfModeSkin.lua, #822).
R("ProfModeSkin", DR.ProfModeSkin.K, {
  CELL = "percent|a pack is the spawn points on one cell of this size|",
  SKIN_SEC = "s|the skin cast and its loot|ESTIMATE",
  KILL_SEC = "s|a kill when the kill model (Waste.KillSec) can't say|ESTIMATE",
  RESPAWN_SEC = "s|a reached spawn point stays empty this long; a pack's loop is never shorter|ESTIMATE",
  ARRIVE_YD = "yd|this close to the beast's point it counts as cleared|",
  OVER = "levels|a beast more than this above you is no target|",
  DANGER_SEC = "s|the price of a pack with a camp 3+ above you, per loop|ESTIMATE",
  SWITCH = "x|the pack you are on keeps going until another one's rate beats it by this factor|",
  HOLD_SEC = "s|the beast the arrow points at keeps it against one this much closer|",
  LEVELS_MAX = "levels|levels of a beast's range priced (a wider range is cut from its low end)|",
  CACHE_SEC = "s|a map's beast spawns are listed again after this|",
  MAPS_SEC = "s|the maps with spawns of learned beasts (the zone scan's list) are listed again after this|",
})
-- ... its other zones and the trainer at the rank cap (prof/ProfModeZone.lua, #821).
R("ProfModeZone", DR.ProfModeZone.K, {
  HORIZON_SEC = "s|the gathering a zone switch or a trainer trip is priced over|ESTIMATE",
  SWITCH = "x|another zone's gain over the horizon beats this map's by this factor|",
  RESCAN_SEC = "s|the other maps' best places are scanned again after this long|",
  RESCAN_RANK = "skill|... or after this many points|",
  CHOOSE_SEC = "s|the zone and trainer choice is priced again after this long or a new map|",
  MAPS_PER_TICK = "maps|other maps scanned a tick|",
  PRICED = "maps|the best other maps by rate whose trip is priced|",
})
-- #824: the Raids gear priority; #893: an absorb's Stamina (the rest of GearMath: TunablesReg2.lua, TunablesRegB.lua).
R("GearMath", DR.GearMath.K, {
  RAID_FROM = "level|the Raids gear priority scores raid targets (USE_RAID) from this level (#824)|",
  ABSORB_STA_S = "s|seconds alive an absorb a second is worth in the stat-table score: x it / HEALTH_PER_STA = Stamina (#893)|ESTIMATE",
  EFFECT_MARK = "x|share of the goal for a set bonus or item effect the model prices at nothing for the role: a mark, never 0 (#1086)|ESTIMATE",
  TIE_SHARE = "x|a new piece must beat the worn one by this share of what the worn one adds, TIE_MARGIN at most; in game the Gear setting (#1385)|owner decision",
  TRASH_SHARE = "x|weight of trash pulls in the dungeon and raid scores; the rest is the boss fights (owner, 21 Dec: boss first, #1164)|",
  BOSS_STUN_IMMUNE = "x|share of the level 58-62 dungeon bosses immune to stuns: 13 of 66 (cMaNGOS MechanicImmuneMask, #1164)|classic",
  RAID_STUN_IMMUNE = "x|share of the level-63 raid bosses immune to stuns: 64 of 65 (cMaNGOS MechanicImmuneMask, #1164)|classic",
  BOSS_GAP_S = "s|from one dungeon boss pull to the next: Scholomance 77 min over 13 encounters (measured clears, #1164)|",
  RAID_BOSS_GAP_S = "s|from one raid boss pull to the next (#1164)|ESTIMATE",
  OUTDOOR_DPS = "x|outdoor enemies' damage against Classic's: +20% in Forever's 1 Dec 2026 hotfix (Kaivax)|forever",
  DUNGEON50_DPS = "x|damage of the enemies in level 50+ dungeons against Classic's: +10% in Forever's 1 Dec 2026 hotfix (Kaivax); raids and lower dungeons unchanged|forever",
  DUNGEON_MIX_FROM = "level|from this character level a dungeon's creature-type effects count at the mix measured on the level 58-62 dungeon bosses (#1169); below, and in raids, the assumed mix|",
  GROUP_PARRY_SHARE = "x|share of a damage dealer's swings in a group that come from the front, where the mob can parry and block: 0, it stands behind (#1276, #1283)|ESTIMATE",
  BOSS_PARRY = "%|a raid boss's chance to parry a swing from the front (the client's CR_EXPERTISE_TOOLTIP; cMaNGOS has 14, #1283)|forever",
  MOB_RESIST_SHARE = "x|share of the mobs with any resistance to a school: the level 58-62 dungeon bosses 4%, trash 10%, at TRASH_SHARE (cMaNGOS, #962, #1169)|ESTIMATE",
  VULNERABLE_RATE = "x|spell damage a point of piercing under 0 resistance adds to a creature, against a point over 0 (the client's Spell Piercing tooltip, #1276)|forever",
})
-- #947: the PvP gear model (gear/K.lua K_PVP, docs/gear/pvp.md); a type's own value wins over GearPvP.
R("GearPvP", DR.GearMath.K_PVP, {
  PVP_KILL_SHARE = "x|burst against staying alive in the pvp goals: the power of the burst|ESTIMATE",
  PVP_BURST_S = "s|the kill window|ESTIMATE",
  PVP_FIGHT_S = "s|how long the mana must last|ESTIMATE",
  PVP_FOCUS_S = "s|the focus on you deals a typical player's health in this long, before any defense|ESTIMATE",
  PVP_PHYS_SHARE = "x|the physical part of the focus; the rest is spells|ESTIMATE",
  PVP_ENEMY_CRIT = "%|an enemy player's crit chance|ESTIMATE",
  PVP_SPELL_MISS = "%|the focus's spells that miss you|classic",
  PVP_CLOTH = "x|cloth targets, a share beside leather, mail and plate|ESTIMATE",
  PVP_LEATHER = "x|leather targets, a share|ESTIMATE",
  PVP_MAIL = "x|mail targets, a share|ESTIMATE",
  PVP_PLATE = "x|plate targets, a share|ESTIMATE",
  PVP_FC_KILL_SHARE = "x|PVP_KILL_SHARE of a flag carrier (a tank spec in a battleground)|ESTIMATE",
  PVP_HEAL_OTHERS = "switch|a healing spec's burst is healing (1) or its own damage (0)|",
  PVP_SELF_HEAL = "x|a healing spec's time on itself when alone|ESTIMATE",
  PVP_RUN_S = "s|seconds on foot of a fight and the gap after it, which run speed shortens|ESTIMATE",
  PVP_FC_RUN_S = "s|PVP_RUN_S of a flag carrier: it runs the flag home on foot|ESTIMATE",
  PVP_TARGET_RES = "points|an enemy player's resistance to each school at 60, less by level: Mark of the Wild on half of them; piercing past it adds nothing (#1276)|ESTIMATE",
})
R("GearPvPDuel", DR.GearMath.PVP_TYPES.duel, {
  PVP_BURST_S = "s|the kill window in a duel|ESTIMATE",
  PVP_FOCUS_S = "s|the focus on you in a duel: one enemy|ESTIMATE",
  PVP_HEAL_OTHERS = "switch|in a duel a healing spec has nobody else to heal|",
  PVP_RUN_S = "s|seconds on foot in a duel: closing in and kiting; nobody runs between duels|ESTIMATE",
  PVP_TARGET_RES = "points|an enemy player's resistance in a duel: racial traits and gear, no group's buff (#1276)|ESTIMATE",
})
R("GearPvPWorld", DR.GearMath.PVP_TYPES.world, {
  PVP_KILL_SHARE = "x|burst against staying alive in world PvP: not dying is already a win|ESTIMATE",
  PVP_BURST_S = "s|the kill window in world PvP|ESTIMATE",
  PVP_FIGHT_S = "s|how long the mana must last in world PvP: you start without a full bar|ESTIMATE",
  PVP_FOCUS_S = "s|the focus on you in world PvP: one or a few enemies|ESTIMATE",
  PVP_LEATHER = "x|leather targets in world PvP: rogues and druids out of stealth|ESTIMATE",
  PVP_HEAL_OTHERS = "switch|in world PvP a healing spec has nobody else to heal|",
  PVP_RUN_S = "s|seconds on foot in world PvP: reaching and leaving a fight in the open|ESTIMATE",
  PVP_TARGET_RES = "points|an enemy player's resistance in world PvP: racial traits and gear, few buffs (#1276)|ESTIMATE",
})
-- #839: /dr only (route/nav/Only.lua, route/nav/OnlyOrder.lua): the list's size and the order of its steps.
R("Only", DR.Only.K, {
  MAX_IDS = "quests|one /dr only list holds at most this many|",
  PASSES = "moves|improving moves (2-opt, or-opt) per step of the list at most, after the nearest-neighbour order|",
  FAR_SEC = "s|a leg on another map the travel net can't price|ESTIMATE",
  NOPOS_SEC = "s|a leg to or from a step the data places nowhere|ESTIMATE",
  RUN_YDS = "yd/s|a leg on one map the travel net can't price is walked at this|ESTIMATE",
  SAME_YD = "yd|hand-ins this close (or at one NPC) are one stop, done together|",
})
-- #1239: the goals of the Plans list (ui/GoalPlansRep.lua)
R("GoalsRep", DR.Goals.RepK, {
  LEVEL = "level|the lowest character level reputation goals show at|the lowest gear level in RepGear.lua",
  SHOW = "items|the gear a reputation row names|HAND",
})
-- #1574: every faction to Exalted (ui/GoalPlansExalted.lua)
R("GoalsExalted", DR.Goals.ExaltedK, {
  LEVEL = "level|the plans to Exalted show from this level|ESTIMATE",
  QUESTS = "quests|one-time quests a round of such a plan takes|HAND",
  ROUND_SEC = "s|the farm of one round of turn-ins|HAND",
  LOOK_SEC = "s|after the bags changed, a running plan's hand-in is looked at|HAND",
})
R("GoalsTravel", DR.Goals.TravelK, { FP_LEVEL = "level|the plans for every flight point of a continent show from this level|ESTIMATE" })

-- #857: plan codes (route/nav/PlanCode.lua): the steps one install holds, the router-ordered part, the paste's size.
R("PlanCode", DR.PlanCode.K, {
  WINDOW = "steps|route steps one install of a plan code holds; the next part goes in when the route runs out|",
  MAX_CHARS = "characters|a pasted plan code longer than this is refused before it is unpacked|",
  HINT_SEC = "s|#911: a code's fly or hearth step that adds more than this to the router's own way from where you are is passed|ESTIMATE",
  HEARTH_SEC = "s|#911: the Hearthstone's cast, when a code's hearth step is priced against the router's way|ESTIMATE",
  OBJECTIVE_SEC = "s|#1246: a quest step's objectives in the max-level plan bar's time left, when the code gives no sec for it|ESTIMATE",
})

-- #1231: the task pool's order (route/PlanPoolCost.lua, route/PlanPoolSearch.lua)
R("PoolSearch", DR.PlanPool.K, {
  ON = "switch|the pool's order is searched by the leveling router's cost and beam; 0: nearest stop first, then 2-opt and or-opt|",
  SLICE_MS = "ms|a frame gives the pool's order search at most this|",
  LNS_MS = "ms|CPU one repair of the pool's order takes at most (four a search), after the beam|",
  LNS_TRIES = "tries|neighbourhoods the repair of the pool's order tries at most|",
  LNS_STOPS = "stops|stops one try of the repair takes out at most|",
  LNS_FIRST = "times|a pool's first search tries this many times as many neighbourhoods, in as much more time (#1383)|",
  LNS_FIRST_STOPS = "stops|and one try of it takes out this many stops at most|",
  WAIT_SEC = "s|a search of the pool's order waits this long at most for the travel network and your position (#1510)|ESTIMATE",
  LNS_WORSE = "share|a repair try this much dearer than the order in work is still gone on from, falling to 0|ESTIMATE",
  GAIN_SEC = "s|the order in hand is replaced only by one that saves more than this|owner's rule (#1232)",
  GAIN_SHARE = "share|and more than this share of the time left|owner's rule (#1232)",
  MOVES = "switch|a bind, a Hearthstone or a flight that pays goes into a plan's route as a step with its minutes|",
  BINDS = "binds|binds put into one order at most|",
  BIND_INNS = "inns|a search orders its line round a bind at this many inns, before it knows that the bind pays (#1417); 0: none|",
  BIND_GAIN = "s|a bind goes into a plan's order when it saves at least this, its own time taken off|ESTIMATE",
  FLY_GAIN = "s|a flight is a step of its own when it saves at least this over the way on foot|ESTIMATE",
  MOVE_KEEP = "share|a travel move in front of NOW stays while it saves this share of what it had to save to go in, from where you stand (#1525)|ESTIMATE",
})
-- #1416: a quest with several givers in a plan (route/PlanPoolGivers.lua).
R("PlanGivers", DR.PlanPool.Givers.K, {
  ON = "switch|a plan's quest with several givers keeps the giver its order was made with; 0: the nearest at every build|",
  SEARCH = "switch|the search of the plans' order tries a quest's other givers|",
  MOST = "givers|givers of one quest the search tries at most, the nearest ones|ESTIMATE",
  SAME_YD = "yd|givers this close are one choice; this far from a giver you have left it|ESTIMATE",
  THERE_YD = "yd|this close to a giver with its quest still to take you are at it|ESTIMATE",
  THERE_SEC = "s|this long at a giver that gives nothing, then left: it is not there, another one is taken|ESTIMATE",
  GUESS = "switch|a plan's step with no known place goes to a stop the route makes in its zone; 0: the middle of the zone|",
})
-- #1336: what a plan's steps need with you (route/PlanPoolCost.lua, Pool.Items).
R("PlanItems", DR.PlanPool.Items.K, {
  CRAFT_SEC = "s|one craft for a plan's need takes this when the client does not say its cast time|ESTIMATE",
  DEPTH = "crafts|crafts in a row a plan's need is made by at most (ore, bar, transmute)|",
  STOPS = "stops|stops of the plan a new stop is tried between when a buy is weighed against a craft|",
})
-- #1232: holding course in plan mode (route/PlanPoolHold.lua).
R("PlanHold", DR.PlanHold.K, {
  QUIET_SEC = "s|active time after a switch in which no other comes|owner's rule (#1232)",
  LEG_YD = "yd|this far from where NOW began (or a quarter of a short way) you are on its leg: its end stays the target|ESTIMATE",
  OFF_SEC = "s|the way to NOW longer than at its start by this: you went elsewhere, the leg holds no more|ESTIMATE",
  ASIDE_SEC = "s|a stop this near goes in front of the leg's end when the order is faster by PoolSearch.GAIN_SEC for it (#1525)|ESTIMATE",
  LOOK_SEC = "s|from an event (a hand-in, a landing) to the look at the order: the log has settled|ESTIMATE",
})
-- #1232: the flip counter (data/RecorderFlips.lua).
R("RecorderFlips", DR.Recorder.FlipK, {
  EVENT_SEC = "s|a change of NOW this soon after an event is the event's, else it is a flip|ESTIMATE",
})
-- #1450: group loot records (data/RecorderRolls.lua).
R("RecorderRolls", DR.Recorder.RollK, {
  GOT_MIN = "quality|in an instance, another's loot without a roll is recorded (rw got) from this quality up|",
  WON_SEC = "s|the winner's \"receives loot\" line this soon after the win is the same item, not a second record|",
})
R("RecorderKills", DR.Kills.K, {
  CAP = "level|from here a kill gives no XP, so the recorder counts it itself (kn, #1410)|",
  KEEP = "mobs|remembered before the older half is forgotten|",
  LOOT_AFTER = "s|a corpse looted this long after a fight can still be your kill|ESTIMATE",
  SKIN_CAST = "s|a loot window this soon after Skinning is a skin, no kill|ESTIMATE",
  RECAP_TRY = "s|between reads of the death recap (dk)|",
  RECAP_TRIES = "reads|the recap can fill a moment after the death|",
  RECAP_OLD = "s|an older killing blow is the death before's|",
})
R("Journey", DR.Journey.K, {
  WHOLE = "s|counting that began this soon into a level still has the whole level (#1410)|",
  DING_SAME = "s|a kill or quest this soon after a level-up is the one that gave it|",
})
-- #1233: group steps of the plans' dungeon runs (route/PlanPoolGroup.lua).
R("PlanGroup", DR.PlanGroup.K, {
  OUT_SEC = "s|outside a dungeon for less than this after being in it, its run stays NOW|ESTIMATE",
})

-- #1577: a plan's giver that is not there (route/PlanPoolShut.lua).
R("PlanShut", DR.PlanPool.Shut.K, {
  GAP_SEC = "s|this long without a look (a fight, a flight), the time at a giver's empty spot starts again|ESTIMATE",
})

-- #1581: the ways to a plan's item (route/PlanWays.lua).
R("PlanWays", DR.PlanPool.Ways.K, {
  DROP = "share|a drop whose chance the data does not have counts as this one (tools/gear_plans.py UNKNOWN_DROP)|ESTIMATE",
})

-- #1036: our own auction scan as a price source (prof/Recipes.lua); more of Craft.K, merged with RegB.
R("Craft", DR.Craft.K, {
  SCAN_MAX_AGE = "s|our own auction scan's price counts for this long (7 days)|ESTIMATE",
  DE_RARE_PCT = "%|a disenchanting material without a price counts as nothing under this chance: only the 0.5% crystal of a high blue is|ESTIMATE",
})

-- #1027: a set of a Model constant empties the kill memo (ModelGold.lua); Register keeps the docs given in RegB.
R("Model", DR.Model.K, {
  PATH = "x|a straight line times this is the walk, from PATH_YD on: RouterDefaults.pathFactor, PlanSearch.path, Death.PATH and the live router start from it|measured (#1054, tools/walk_measure.py)",
  PATH_NEAR = "x|the same for a short walk; the live router and the travel network start from it|measured (#1054, tools/walk_measure.py)",
  PATH_YD = "yd|the walk factor reaches PATH at this distance|",
  TALK_SEC = "s|a pick-up's talk: Live.TALK_SEC starts from it|",
  HANDIN_SEC = "s|a turn-in's talk: Live.HANDIN_SEC starts from it|",
}, DR.Model.Forget)

-- data/text/UploadNote.lua (#1026): the "please upload" notice when recorded play does not reach the website.
R("UploadNote", DR.UploadNote.K, {
  RATE = "records/h|records an hour of play at most (the largest real save), so the hours never overstate|",
  FIRST_HOURS = "h|unsent play before any notice|",
  STALE_DAYS = "days|this character's last upload this old, with FIRST_HOURS unsent: a stopped upload|",
  REPEAT = "s|between two chat lines of one reason for a character|",
  DELAY = "s|after login before the chat line|",
  AFTER_FIGHT = "s|after a fight before a held line|",
})

-- data/Recs.lua (#1026): closed sessions packed into a few text blocks (Lua 5.1's constants limit a chunk).
R("Recs", DR.Recs.K, {
  BLOCK = "bytes|a packed block at most (one string in the saved file)|",
  PACK_SLICE = "records|records packed a frame after login|",
  PLAY_BYTES = "bytes|the play records kept in the saved file (sessions + upload field); past it the oldest go|",
  KEEP = "sessions|the newest sessions the budget never drops|",
  ARRAY_MAX = "records|closed records in arrays past this drop oldest first (packing failed; Lua 5.1 constants)|",
})

-- ui/Bags.lua (#1021): the open bags' repaint after a bag change
R("UIBags", DR.UI.BagsK, {
  SLICE_MS = "ms|the repaint paints item buttons for this long a frame (debugprofilestop's clock)|",
  WAIT_MAX = "tries|the repaint waits for the gear scan's job at most this many 0.1 s tries, then paints with what it has|",
})

-- #1309: a healer's mana in a boss fight (gear/HealMana.lua); CAST_REGEN_LOSS (TunablesReg2.lua) stays everyone else's.
R("GearMath", DR.GearMath.K, {
  GAP_S = "s|one solo fight to the next pull, no stop (#1470): the median of 2,020 recorded gaps up to 120 s|measured",
  HEAL_REGEN_LOSS_RAID = "x|share of a raid healer's spirit regeneration lost to casting: 5% of the fight is out of the five second rule|ESTIMATE",
  HEAL_REGEN_LOSS_DUNGEON = "x|the same in a dungeon boss fight: 15% of it|ESTIMATE",
  HEAL_RAID_BUFFS = "x|share of a raid's mana buffs a healer has: Wisdom, Kings, Intellect, Mark, Divine Spirit|ESTIMATE",
  HEAL_PARTY_SHARE = "x|chance that one of the 4 others in a party is a given class, 1 - (8/9)^4|ESTIMATE",
  HEAL_POTIONS_RAID = "x|share of a raid boss fight's mana potion cooldowns a healer uses|ESTIMATE",
  HEAL_POTIONS_DUNGEON = "x|the same in a dungeon: none, the group drinks before the boss|ESTIMATE",
  POTION_COOLDOWN_S = "s|the mana potions' shared cooldown (client ItemEffect, category 4)|forever",
  HEAL_SWING_SHARE = "x|share of a boss fight a paladin healer swings at the boss between heals|ESTIMATE",
  HEAL_WISDOM_PROC = "x|chance that such a swing lands and Judgement of Wisdom gives its mana: 85% x 50%|ESTIMATE",
})

-- The next boss (dungeon/Loot.lua): when an earlier living boss counts as skipped, and the side you are on (#1374)
R("DungeonSkip", DR.Dungeon.SKIP, {
  PASS_YD = "yd|a living boss this near the walk of your group's kills was passed: skipped, never next again (#1374)|ESTIMATE",
  NEAR_YD = "yd|an earlier living boss nobody passed is still next within this walk of the last kill (#1374)|ESTIMATE",
  DETOUR_YD = "yd|or when going by it adds at most this to the walk to the next boss (#1374)|ESTIMATE",
  SIDE_MOBS = "creatures|this many different creatures of another side in a row move you to that side (#1374)|ESTIMATE",
})

DR.Tunables.Loaded() -- (the last file of DingRush_Tuning.toc)
