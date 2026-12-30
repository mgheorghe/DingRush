-- DingRush: the class trainer's want rules (new #65), data only; Train reads them (Train.Rule, Train.Want).
-- Adding a class, a tree or a spell is an edit here. The whys and seconds are Classic leveling ESTIMATES (what each
-- spec casts solo and in dungeons), not measurements.
local _, DR = ...
local T = DR.Train
if not T then return end

-- #473: starter-zone class trainers, the last level their list teaches (cMaNGOS trainer_spells).
T.CAPS = {
  [198] = 6, [375] = 6, [459] = 6, [460] = 6, [837] = 6, [895] = 6, [911] = 6, [912] = 6,
  [915] = 6, [916] = 6, [925] = 8, [926] = 8, [944] = 6, [2119] = 6, [2122] = 6, [2123] = 6,
  [2124] = 6, [2126] = 6, [3059] = 6, [3060] = 6, [3061] = 6, [3062] = 6, [3153] = 6, [3154] = 6,
  [3155] = 6, [3156] = 6, [3157] = 6, [3593] = 6, [3594] = 6, [3595] = 6, [3596] = 6, [3597] = 6,
  [3707] = 6, [5884] = 6,
}

local RAISE = "raises a party member after a wipe: a run back saved"
local RAISE_RANK = "a later rank only raises with more health and mana"

-- RULES[class token][talent tree] = rows by role; tree "_" is every tree. The most specific row wins; a spell no row names is
-- weighed by its power rank (Train.POWER / SHARES), else trained when gold allows; your own pick wins over every row.
-- Row fields (docs/DESIGN-V6.md "TrainRules rows"): the spell names plus skip / high / normal = "why", from, upto, low, gain, price.
T.RULES = {
  ---------------------------------------------------------------- Paladin
  PALADIN = {
    _ = {
      { "Shadow Resistance Aura", "Frost Resistance Aura", "Fire Resistance Aura",
        skip = "a resistance aura: no use while leveling" },
      { "Sense Undead", skip = "tracking undead finds nothing a quest needs" },
      { "Turn Undead", skip = "turned undead come back; killing them is quicker" },
      { "Holy Wrath", skip = "undead and demons only, a long cast for a lot of mana" },
      { "Divine Intervention", skip = "saves a raid member at the cost of your life" },
      { "Blessing of Sacrifice", skip = "moves a party member's damage to you: a raid tool" },
      { "Seal of Justice", normal = "stops runners; few leveling mobs run far", low = true },
      { "Greater Blessing of Might", "Greater Blessing of Wisdom", "Greater Blessing of Kings",
        "Greater Blessing of Salvation", "Greater Blessing of Light", "Greater Blessing of Sanctuary",
        normal = "a party-wide blessing for a reagent: group play", low = true },
      { "Redemption", upto = 1, normal = RAISE, price = "sec", sec = 60 },
      { "Redemption", from = 2, normal = RAISE_RANK, price = "sec", sec = 2 },
      tank = {
        { "Righteous Fury", high = "the threat a tank holds" },
        { "Blessing of Salvation", skip = "it sheds threat, the tank's job" },
      },
      healer = {
        { "Holy Light", "Flash of Light", high = "a healer's heals" },
        { "Righteous Fury", skip = "threat a healer never wants" },
      },
      dps = {
        { "Righteous Fury", skip = "threat a damage dealer sheds" },
      },
    },
    -- a shield tank (Forever): Righteousness, Consecration and Holy Shield; Devotion or Retribution Aura
    Protection = {
      { "Exorcism", normal = "undead and demons: over twice Consecration's damage for the mana on one target" },
      { "Hammer of Wrath", normal = "a ranged finisher; twice Consecration's damage for the mana on one target" },
      { "Blessing of Salvation", skip = "it sheds threat, the tank's job" },
      { "Blessing of Light", "Seal of Light", skip = "a solo tank heals with Holy Light; Wisdom's mana is worth more" },
      { "Concentration Aura", skip = "a caster's aura; the tank keeps Devotion or Retribution" },
      { "Seal of the Crusader", from = 2, skip = "Righteousness is the tank's seal; rank 1 judges the debuff" },
      { "Holy Shield", high = "the tank's block and threat" },
      { "Righteous Fury", high = "the threat a tank holds" },
      { "Devotion Aura", normal = "the tank's armor aura in a group" },
    },
    -- two-hander: Command or Righteousness, the Crusader judgement, Retribution Aura, Exorcism on undead
    Retribution = {
      { "Seal of Command", high = "Retribution's seal for a slow two-hander" },
      { "Blessing of Light", "Seal of Light", skip = "Wisdom's mana is worth more to a melee leveler" },
      { "Concentration Aura", skip = "a caster's aura; Retribution keeps its own" },
      { "Seal of the Crusader", normal = "the opener's judgement" },
    },
    -- the healer: Holy Light, Flash of Light, Holy Shock; Concentration in groups
    Holy = {
      { "Holy Shock", high = "Holy's instant heal and nuke" },
      { "Holy Light", "Flash of Light", high = "a healer's heals" },
      { "Cleanse", normal = "removes poisons, diseases and magic in groups" },
      { "Concentration Aura", normal = "casting without pushback in a group" },
      { "Blessing of Light", "Seal of Light", normal = "more healing, a Holy paladin's own" },
    },
  },

  ---------------------------------------------------------------- Warrior
  WARRIOR = {
    _ = {
      tank = {
        { "Sunder Armor", "Taunt", "Revenge", "Shield Block", "Shield Bash", "Demoralizing Shout",
          high = "a tank's threat and mitigation" },
        { "Shield Wall", "Challenging Shout", "Mocking Blow", "Disarm", normal = "a tank's emergency tools" },
        { "Intimidating Shout", skip = "a fear sends mobs into more pulls" },
      },
      dps = {
        { "Taunt", "Mocking Blow", "Challenging Shout", skip = "a taunt pulls the mobs off the tank onto you" },
        { "Intimidating Shout", skip = "a fear sends mobs into more pulls" },
        { "Revenge", "Shield Block", "Shield Wall", "Shield Bash", skip = "a shield ability; you fight without one" },
        { "Disarm", skip = "a Defensive Stance tool for a tank" },
        { "Sunder Armor", from = 2, skip = "rage a damage dealer spends on strikes; rank 1 for a sunder in a group" },
      },
    },
    Arms = {
      { "Mortal Strike", "Overpower", high = "Arms' strikes with a two-hander" },
      { "Execute", "Hamstring", "Charge", normal = "Arms' rotation" },
      { "Slam", normal = "with a slow two-hander between swings" },
      { "Pummel", "Whirlwind", "Intercept", normal = "a Berserker Stance swap" },
    },
    Fury = {
      { "Bloodthirst", "Whirlwind", "Execute", high = "Fury's strikes" },
      { "Slam", skip = "Fury dual-wields; Slam stops the swings" },
      { "Pummel", "Intercept", "Berserker Rage", normal = "Berserker Stance's tools" },
    },
    Protection = {
      { "Shield Slam", high = "Protection's strike and threat" },
      { "Slam", skip = "a shield tank has no two-hander" },
      { "Whirlwind", "Recklessness", "Pummel", skip = "Berserker Stance: not a tank's; Shield Bash interrupts" },
      { "Intercept", normal = "a Berserker Stance charge", low = true },
      { "Cleave", "Thunder Clap", normal = "threat on a pull of several" },
    },
  },

  ---------------------------------------------------------------- Hunter
  HUNTER = {
    _ = {
      { "Track Undead", "Track Elementals", "Track Demons", "Track Giants", "Track Dragonkin", "Track Hidden",
        skip = "a tracking few quests need: Beasts and Humanoids do" },
      { "Beast Lore", skip = "shows a beast's stats: no use while leveling" },
      { "Scare Beast", skip = "the pet holds aggro; a scared beast comes back" },
      { "Eyes of the Beast", "Eagle Eye", skip = "scouting only" },
      { "Aspect of the Wild", skip = "nature resistance: a raid aspect" },
      { "Aspect of the Beast", skip = "untrackable by beasts: not a leveling aspect" },
      { "Distracting Shot", skip = "the pet holds aggro" },
      { "Flare", skip = "shows stealthed players: PvP" },
      { "Tranquilizing Shot", skip = "removes a raid boss's frenzy" },
      { "Viper Sting", skip = "drains mana: PvP" },
      { "Scorpid Sting", skip = "Serpent Sting deals the damage" },
      { "Aspect of the Cheetah", high = "run speed before the mount" },
      { "Mend Pet", high = "keeps the pet that tanks alive" },
      { "Aspect of the Pack", normal = "run speed for a group", low = true },
      { "Multi-Shot", normal = "a second shot and dungeon pulls" },
    },
    ["Beast Mastery"] = {
      { "Immolation Trap", "Explosive Trap", from = 2, normal = "usable in combat, and more damage for the mana than a shot", low = true },
      { "Disengage", from = 2, skip = "the pet holds aggro" },
    },
    Marksmanship = {
      { "Aimed Shot", "Multi-Shot", high = "Marksmanship's shots" },
      { "Immolation Trap", "Explosive Trap", from = 2, normal = "usable in combat, and more damage for the mana than a shot", low = true },
    },
    Survival = {
      { "Raptor Strike", high = "Survival's melee" },
      { "Mongoose Bite", "Counterattack", "Wyvern Sting", "Immolation Trap", "Explosive Trap", normal = "Survival's traps and melee" },
    },
  },

  ---------------------------------------------------------------- Rogue
  ROGUE = {
    _ = {
      { "Distract", skip = "a pull trick; open from stealth instead" },
      { "Detect Traps", "Disarm Trap", skip = "few traps while leveling" },
      { "Expose Armor", skip = "combo points a leveler spends on Eviscerate" },
      { "Sap", from = 2, skip = "rank 1 saps as well; later ranks only last longer" },
      { "Feint", from = 2, skip = "threat off for a raid; rank 1 for a group" },
      { "Slice and Dice", normal = "attack speed for a long fight; most mobs die before it pays" },
      { "Pick Pocket", normal = "coins and lockboxes from humanoids", price = "copper", copper = 150 },
      { "Pick Lock", normal = "lockboxes, locked chests and doors: gold and the Lockpicking quests",
        price = "copper", copper = 300 },
    },
    Assassination = {
      { "Backstab", high = "Assassination's dagger strike" },
      { "Garrote", "Ambush", "Rupture", normal = "dagger openers and bleeds" },
    },
    Combat = {
      { "Backstab", from = 2, skip = "needs a dagger; Combat swings a sword or a mace" },
      { "Ambush", from = 2, skip = "a dagger opener; Combat opens with Cheap Shot" },
      { "Garrote", from = 2, skip = "Combat opens with Cheap Shot or Sinister Strike" },
      { "Rupture", from = 2, skip = "Eviscerate kills a leveling mob quicker" },
    },
    Subtlety = {
      { "Hemorrhage", "Ambush", "Backstab", high = "Subtlety's openers and builder" },
      { "Garrote", normal = "an opener's bleed" },
    },
  },

  ---------------------------------------------------------------- Priest
  PRIEST = {
    _ = {
      { "Mind Vision", skip = "scouting only" },
      { "Mind Soothe", skip = "pulls are short; kill what comes" },
      { "Mana Burn", skip = "a mana drain: PvP" },
      { "Mind Control", skip = "PvP and dungeon tricks" },
      { "Shadow Protection", skip = "shadow resistance: a raid buff" },
      { "Elune's Grace", "Feedback", skip = "a PvP racial" },
      { "Power Word: Shield", high = "the leveling priest's shield: no pushback, less rest" },
      { "Desperate Prayer", high = "a free heal on a cooldown" },
      { "Fear Ward", normal = "dungeon fears" },
      { "Levitate", normal = "falls and water", price = "sec", sec = 5 },
      { "Resurrection", upto = 1, normal = RAISE, price = "sec", sec = 60 },
      { "Resurrection", from = 2, normal = RAISE_RANK, price = "sec", sec = 2 },
      healer = {
        { "Heal", "Greater Heal", "Flash Heal", "Renew", high = "a healer's heals" },
        { "Prayer of Healing", normal = "the party heal" },
      },
    },
    -- Shadow Word: Pain, Mind Blast, Mind Flay, the shield and a wand
    Shadow = {
      { "Smite", from = 2, skip = "Shadow casts Mind Blast and Mind Flay" },
      { "Holy Fire", skip = "a Holy nuke with no Shadow talent behind it" },
      { "Shackle Undead", normal = "dungeon crowd control on undead", low = true },
      { "Prayer of Healing", "Greater Heal", skip = "a healer's heals; Shadow shields and drains" },
      { "Devouring Plague", "Touch of Weakness", "Vampiric Embrace", high = "Shadow's damage and drain" },
    },
    -- solo: Holy Fire, Smite, Shadow Word: Pain; the healer in a group
    Holy = {
      { "Holy Fire", "Smite", high = "Holy's nukes while leveling" },
      { "Holy Nova", normal = "AoE heal and damage" },
      { "Shackle Undead", normal = "dungeon crowd control on undead" },
    },
    Discipline = {
      { "Inner Fire", high = "Discipline's armor" },
      { "Holy Fire", normal = "an opener" },
      { "Shackle Undead", normal = "dungeon crowd control on undead" },
    },
  },

  ---------------------------------------------------------------- Shaman
  SHAMAN = {
    _ = {
      { "Frost Resistance Totem", "Fire Resistance Totem", "Nature Resistance Totem",
        skip = "a resistance totem: no use while leveling" },
      { "Windwall Totem", "Sentry Totem", "Tranquil Air Totem", skip = "a PvP or raid totem" },
      { "Grounding Totem", normal = "takes a harmful spell off the party every 10 seconds", low = true },
      { "Tremor Totem", normal = "dungeon fears", low = true },
      { "Disease Cleansing Totem", skip = "few diseases while leveling; Cure Disease does it" },
      { "Far Sight", skip = "scouting only" },
      { "Frostbrand Weapon", skip = "Rockbiter, Flametongue and Windfury hit harder" },
      { "Ghost Wolf", high = "run speed before the mount" },
      { "Water Breathing", normal = "underwater quests", price = "sec", sec = 10 },
      { "Water Walking", normal = "crosses lakes and rivers", price = "sec", sec = 8 },
      { "Astral Recall", normal = "a second Hearthstone", price = "sec", sec = 400 },
      healer = {
        { "Healing Wave", "Lesser Healing Wave", "Chain Heal", "Mana Spring Totem", high = "a healer's heals and mana" },
      },
    },
    -- melee: Rockbiter then Windfury, Earth and Flame Shock, Strength of Earth and Windfury Totem
    Enhancement = {
      { "Windfury Weapon", "Stormstrike", "Strength of Earth Totem", "Windfury Totem",
        high = "Enhancement's melee" },
      { "Chain Lightning", skip = "Enhancement melees; its mana goes to shocks" },
      { "Lightning Bolt", from = 5, normal = "Maelstrom Weapon's free bolt (from 37) wants the top rank" },
    },
    Elemental = {
      { "Chain Lightning", "Flame Shock", "Searing Totem", high = "Elemental's damage" },
      { "Grace of Air Totem", skip = "agility for melee" },
      { "Windfury Weapon", normal = "melee between casts", low = true },
    },
    Restoration = {
      { "Healing Wave", "Lesser Healing Wave", "Chain Heal", "Mana Spring Totem", high = "a healer's heals and mana" },
      { "Grace of Air Totem", skip = "agility for melee" },
      { "Windfury Weapon", normal = "melee while leveling", low = true },
    },
  },

  ---------------------------------------------------------------- Mage
  MAGE = {
    _ = {
      { "Detect Magic", skip = "shows buffs: no use while leveling" },
      { "Amplify Magic", "Dampen Magic", skip = "a raid healer's tool" },
      { "Polymorph: Pig", "Polymorph: Turtle", skip = "the same sheep, another animal" },
      { "Conjure Water", high = "free water: less rest and gold" },
      { "Conjure Food", normal = "free food" },
      { "Conjure Mana Agate", "Conjure Mana Jade", "Conjure Mana Citrine", "Conjure Mana Ruby",
        normal = "a free mana potion" },
      { "Slow Fall", normal = "cliffs and shortcuts", price = "sec", sec = 5 },
      { "Teleport: Stormwind", normal = "city trips: trainer, bank, auction house", price = "travel",
        dest = "Stormwind, Elwynn" },
      { "Teleport: Ironforge", normal = "city trips: trainer, bank, auction house", price = "travel",
        dest = "Ironforge, Dun Morogh" },
      { "Teleport: Darnassus", normal = "city trips: trainer, bank, auction house", price = "travel",
        dest = "Rut'theran Village, Teldrassil" },
      { "Teleport: Orgrimmar", normal = "city trips: trainer, bank, auction house", price = "travel",
        dest = "Orgrimmar, Durotar" },
      { "Teleport: Undercity", normal = "city trips: trainer, bank, auction house", price = "travel",
        dest = "Undercity, Tirisfal" },
      { "Teleport: Thunder Bluff", normal = "city trips: trainer, bank, auction house", price = "travel",
        dest = "Thunder Bluff, Mulgore" },
      { "Portal: Stormwind", "Portal: Ironforge", "Portal: Darnassus", "Portal: Orgrimmar", "Portal: Undercity",
        "Portal: Thunder Bluff", normal = "a portal for the party; the teleport takes you there", price = "sec",
        sec = 3 },
    },
    Frost = {
      { "Fireball", from = 2, skip = "Frost casts Frostbolt" },
      { "Scorch", "Flamestrike", skip = "a fire spell with no Frost talent behind it" },
      { "Frost Nova", "Cone of Cold", "Ice Barrier", high = "Frost's control and AoE" },
      { "Blizzard", normal = "AoE pulls" },
    },
    Fire = {
      { "Frostbolt", from = 2, skip = "Fire casts Fireball; rank 1 Frostbolt slows a runner" },
      { "Fireball", "Scorch", "Blast Wave", high = "Fire's nukes" },
      { "Pyroblast", "Flamestrike", normal = "an opener and AoE" },
      { "Blizzard", "Cone of Cold", from = 2, skip = "Flamestrike and Blast Wave are Fire's AoE" },
    },
    -- Arcane levels on Frostbolt and Arcane Missiles with Arcane Explosion on pulls of several
    Arcane = {
      { "Fireball", from = 2, skip = "Arcane levels on Frostbolt and Arcane Missiles" },
      { "Scorch", "Flamestrike", skip = "a fire spell with no Arcane talent behind it" },
      { "Arcane Explosion", "Arcane Missiles", high = "Arcane's damage" },
    },
  },

  ---------------------------------------------------------------- Warlock
  WARLOCK = {
    _ = {
      { "Detect Invisibility", "Detect Lesser Invisibility", "Detect Greater Invisibility",
        skip = "no invisible mobs while leveling" },
      { "Sense Demons", skip = "tracking demons finds nothing a quest needs" },
      { "Eye of Kilrogg", skip = "scouting only" },
      { "Curse of Tongues", "Curse of Shadow", "Curse of Recklessness", skip = "a raid or PvP curse" },
      { "Curse of the Elements", normal = "10% more magic damage for 5 minutes, beside your Bane" },
      { "Curse of Weakness", from = 2, skip = "Bane of Agony and Curse of the Elements do more" },
      { "Drain Mana", skip = "a mana drain: PvP" },
      { "Ritual of Doom", "Inferno", skip = "a raid summon" },
      { "Create Firestone", skip = "less than a Spellstone for the soul shard" },
      { "Drain Soul", from = 2, skip = "rank 1 takes the soul shard" },
      { "Life Tap", high = "mana without rest" },
      { "Banish", normal = "dungeon crowd control on demons and elementals", low = true },
      { "Enslave Demon", normal = "a stronger demon for a while", price = "sec", sec = 3 },
      { "Ritual of Summoning", normal = "brings a party member to the dungeon", price = "sec", sec = 15 },
      { "Unending Breath", normal = "underwater quests", price = "sec", sec = 10 },
    },
    -- Corruption, Bane of Agony, Drain Life, Shadow Bolt; Drain Soul as the execute
    Affliction = {
      { "Siphon Life", high = "Affliction's drain" },
      { "Immolate", from = 6, skip = "from 40 Wrack does more for less mana" },
      { "Drain Soul", normal = "Affliction's execute" },
      { "Searing Pain", "Soul Fire", skip = "a fire nuke for Destruction" },
    },
    -- the Voidwalker tanks: Health Funnel, Demon Armor
    Demonology = {
      { "Health Funnel", high = "keeps the Voidwalker tanking" },
      { "Demon Armor", "Demon Skin", normal = "armor and health back" },
      { "Searing Pain", "Soul Fire", skip = "a fire nuke for Destruction" },
    },
    Destruction = {
      { "Searing Pain", "Immolate", "Conflagrate", "Shadowburn", high = "Destruction's nukes" },
      { "Soul Fire", normal = "a big opener for a soul shard" },
      { "Create Firestone", normal = "2% spell crits and more Fire damage on your weapon" },
    },
  },

  ---------------------------------------------------------------- Druid
  DRUID = {
    _ = {
      { "Soothe Animal", skip = "kill the beast; soothing saves nothing" },
      { "Cower", skip = "threat off for a raid" },
      { "Travel Form", high = "run speed before the mount" },
      { "Teleport: Moonglade", normal = "a trip to Moonglade", price = "travel", dest = "Moonglade" },
      { "Rebirth", upto = 1, normal = "a raise in combat: a dungeon wipe saved", price = "sec", sec = 20 },
      { "Rebirth", from = 2, normal = RAISE_RANK, price = "sec", sec = 2 },
      tank = {
        { "Bear Form", "Dire Bear Form", "Growl", "Maul", "Swipe", "Demoralizing Roar", high = "a bear tank's tools" },
        { "Challenging Roar", "Frenzied Regeneration", "Bash", "Enrage", normal = "a bear's emergency tools" },
        { "Shred", "Rake", "Ravage", "Pounce", "Ferocious Bite", "Claw", "Rip", from = 2,
          skip = "a bear tank's ranks are Maul and Swipe" },
      },
      healer = {
        { "Healing Touch", "Rejuvenation", "Regrowth", high = "a healer's heals" },
      },
    },
    -- cat (or bear: the role says; with none set both forms are kept)
    ["Feral Combat"] = {
      { "Starfire", "Hurricane", skip = "Feral fights in form" },
      { "Wrath", from = 4, skip = "Feral pulls with a low rank and fights in form" },
      { "Tranquility", skip = "a healer's channel" },
      { "Hibernate", skip = "a Feral druid kills the beast" },
      dps = {
        { "Cat Form", "Ferocious Bite", "Shred", high = "a cat's damage" },
        { "Cower", upto = 1, normal = "threat off in a group; rank 1 is enough", low = true },
        { "Rake", "Ravage", "Pounce", "Prowl", normal = "a cat's openers and bleeds" },
        { "Challenging Roar", skip = "an AoE taunt for a tank" },
        { "Swipe", from = 2, skip = "a bear's AoE; a cat fights one target" },
      },
    },
    Balance = {
      { "Starfire", "Moonfire", "Insect Swarm", "Wrath", high = "Balance's nukes" },
      { "Hurricane", normal = "AoE" },
      { "Hibernate", normal = "dungeon crowd control on beasts and dragonkin" },
      { "Claw", "Rip", "Shred", "Rake", "Ravage", "Pounce", "Ferocious Bite", "Maul", "Swipe",
        from = 2, skip = "Balance casts; the form ranks are Feral's" },
    },
    -- the healer; solo it casts Wrath and Moonfire and fights in bear or cat form with low ranks
    Restoration = {
      { "Healing Touch", "Rejuvenation", "Regrowth", high = "a healer's heals" },
      { "Tranquility", normal = "the party heal" },
      { "Starfire", from = 2, skip = "a healer's mana goes to heals" },
      { "Hurricane", skip = "Balance's AoE" },
      { "Rip", "Ferocious Bite", normal = "the finishers of the cat you quest in" },
      { "Shred", "Rake", "Ravage", "Pounce", from = 2, skip = "Restoration heals; Claw and Maul cover the form fights" },
    },
  },
}
