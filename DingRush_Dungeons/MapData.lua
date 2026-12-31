-- Dungeon area maps (#783): a dungeon's areas as boxes on a 0-1 layout, keyed by the dungeon key. Not to scale: the
-- owner's route maps (research wow/dungeon-maps) are the reference. An area is lit when its name (or an alias in
-- `also`) is the sub-zone text; `bosses` are boss names placed in it. `outer`: the open-world caves, where the client
-- gives a position: map percent box {x0, y0, x1, y1} on uiMap `map` drawn into the area named `area`.
local DR = DingRush

DR.DungeonMaps = {
  Maraudon = {
    outer = { map = 1443, x0 = 26, y0 = 54, x1 = 40, y1 = 72, area = "Maraudon" },
    areas = {
      { name = "Maraudon", label = "Outer caves", x = 0.02, y = 0.02, w = 0.96, h = 0.22,
        also = { "Orange Crystal Pool", "Cavern of Mists" } },
      { name = "Foulspore Cavern", x = 0.02, y = 0.28, w = 0.30, h = 0.30, bosses = { "Noxxion", "Razorlash" },
        also = { "The Noxious Hollow" } },
      { name = "Wicked Grotto", x = 0.35, y = 0.28, w = 0.30, h = 0.30,
        bosses = { "Lord Vyletongue", "Celebras the Cursed" }, also = { "Vyletongue Seat" } },
      { name = "Poison Falls", x = 0.68, y = 0.28, w = 0.30, h = 0.30, bosses = { "Tinkerer Gizlock" } },
      { name = "Earth Song Falls", x = 0.02, y = 0.62, w = 0.62, h = 0.36, bosses = { "Landslide", "Rotgrip" } },
      { name = "Zaetar's Grave", x = 0.67, y = 0.62, w = 0.31, h = 0.36, bosses = { "Princess Theradras" } },
    },
  },
  RagefireChasm = {
    areas = {
      { name = "Entry ramp", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Trogg cavern", x = 0.350, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Oggleflint's chamber", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Oggleflint" } },
      { name = "Earthborer cavern", x = 0.020, y = 0.350, w = 0.465, h = 0.300 },
      { name = "Lava lake", x = 0.515, y = 0.350, w = 0.465, h = 0.300, bosses = { "Taragaman the Hungerer" } },
      { name = "Jergosh's hollow", x = 0.020, y = 0.680, w = 0.465, h = 0.300, bosses = { "Jergosh the Invoker" } },
      { name = "Bazzalan's walkway", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Bazzalan" } },
    },
  },
  Deadmines = {
    areas = {
      { name = "Mine tunnels", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Rhahk'Zor's gate room", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Rhahk'Zor" } },
      { name = "Mast Room", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Sneed's Shredder", "Sneed" } },
      { name = "Goblin Foundry", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Gilnid" } },
      { name = "Docks", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Mr. Smite" }, also = { "Ironclad Cove" } },
      { name = "Galley", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Cookie" } },
      { name = "Upper deck", x = 0.020, y = 0.680, w = 0.465, h = 0.300, bosses = { "Captain Greenskin" } },
      { name = "Captain's cabin", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Edwin VanCleef" } },
    },
  },
  ShadowfangKeep = {
    areas = {
      { name = "Jail", x = 0.020, y = 0.020, w = 0.300, h = 0.300, bosses = { "Rethilgore" } },
      { name = "Courtyard", x = 0.350, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Kitchen", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Razorclaw the Butcher" } },
      { name = "Dining Hall", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Baron Silverlaine" } },
      { name = "West wing", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Commander Springvale" } },
      { name = "Wall Walk", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Odo the Blindwatcher", "Deathsworn Captain" } },
      { name = "Observatory", x = 0.020, y = 0.680, w = 0.465, h = 0.300, bosses = { "Fenrus the Devourer" } },
      { name = "Arugal's chambers", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Wolf Master Nandos", "Archmage Arugal" } },
    },
  },
  BlackfathomDeeps = {
    areas = {
      { name = "Pool of Ask'ar", x = 0.020, y = 0.020, w = 0.300, h = 0.300, bosses = { "Ghamoo-ra" } },
      { name = "Sarevess' grotto", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Lady Sarevess" } },
      { name = "Shrine of Gelihast", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Gelihast" } },
      { name = "Moonshrine Ruins", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Lorgus Jett" } },
      { name = "Moonshrine Sanctum", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Twilight Lord Kelris" } },
      { name = "Forgotten Pool", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Old Serra'kis" } },
      { name = "Aku'mai's Lair", x = 0.020, y = 0.680, w = 0.960, h = 0.300, bosses = { "Aku'mai" } },
    },
  },
  Stockade = {
    areas = {
      { name = "Entrance hall", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Centre block", x = 0.350, y = 0.020, w = 0.300, h = 0.300 },
      { name = "First hallway", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Targorr the Dread" } },
      { name = "West wing", x = 0.020, y = 0.350, w = 0.465, h = 0.300, bosses = { "Bruegal Ironknuckle" } },
      { name = "West rotunda", x = 0.515, y = 0.350, w = 0.465, h = 0.300, bosses = { "Dextren Ward" } },
      { name = "East wing", x = 0.020, y = 0.680, w = 0.465, h = 0.300, bosses = { "Kam Deepfury" } },
      { name = "East rotunda", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Hamhock", "Bazil Thredd" } },
    },
  },
  Gnomeregan = {
    areas = {
      { name = "Emi's cave", x = 0.020, y = 0.020, w = 0.300, h = 0.217, bosses = { "Grubbis" } },
      { name = "The Clean Zone", x = 0.350, y = 0.020, w = 0.300, h = 0.217 },
      { name = "The Dormitory", x = 0.680, y = 0.020, w = 0.300, h = 0.217 },
      { name = "Hall of Gears", x = 0.020, y = 0.268, w = 0.465, h = 0.217, bosses = { "Viscous Fallout" } },
      { name = "Launch Bay", x = 0.515, y = 0.268, w = 0.465, h = 0.217, bosses = { "Electrocutioner 6000" } },
      { name = "Engineering Labs", x = 0.020, y = 0.515, w = 0.960, h = 0.217, bosses = { "Crowd Pummeler 9-60" } },
      { name = "Hallway", x = 0.020, y = 0.762, w = 0.465, h = 0.217, bosses = { "Dark Iron Ambassador" } },
      { name = "Tinkers' Court", x = 0.515, y = 0.762, w = 0.465, h = 0.217, bosses = { "Mekgineer Thermaplugg" } },
    },
  },
  RazorfenKraul = {
    areas = {
      { name = "Entry tunnel", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Roogug's hollow", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Roogug" } },
      { name = "Death's Head camp", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Death Speaker Jargba", "Aggem Thorncurse" } },
      { name = "Ramtusk's rise", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Overlord Ramtusk", "Razorfen Spearhide" } },
      { name = "Bramble bridges", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Earthcaller Halmgar" } },
      { name = "Agathelos's pen", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Agathelos the Raging" } },
      { name = "Bat caves", x = 0.020, y = 0.680, w = 0.465, h = 0.300, bosses = { "Blind Hunter" } },
      { name = "Charlga's hut", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Charlga Razorflank" } },
    },
  },
  RazorfenDowns = {
    areas = {
      { name = "Idol hall", x = 0.020, y = 0.020, w = 0.300, h = 0.465 },
      { name = "Caller's Chamber", x = 0.350, y = 0.020, w = 0.300, h = 0.465, bosses = { "Tuten'kash" } },
      { name = "Murder Pens", x = 0.680, y = 0.020, w = 0.300, h = 0.465 },
      { name = "Bone Pile", x = 0.020, y = 0.515, w = 0.300, h = 0.465, bosses = { "Mordresh Fire Eye" } },
      { name = "Spiral of Thorns", x = 0.350, y = 0.515, w = 0.300, h = 0.465, bosses = { "Glutton", "Ragglesnout" } },
      { name = "Summit of the Spiral", x = 0.680, y = 0.515, w = 0.300, h = 0.465, bosses = { "Amnennar the Coldbringer" } },
    },
  },
  HallOfThanes = {
    areas = {
      { name = "Entrance hall", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "West chamber", x = 0.350, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Anvilmar's Rest", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Faldrim Anvilmar" } },
      { name = "East crypt gallery", x = 0.020, y = 0.350, w = 0.300, h = 0.300 },
      { name = "Dark Iron Ingress", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Magmatus" } },
      { name = "Pillared hall", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Plunder" } },
      { name = "Bridge", x = 0.020, y = 0.680, w = 0.465, h = 0.300 },
      { name = "Reliquary of Kings", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Durgen Dirgehammer" } },
    },
  },
  RuinsOfLordaeron = {
    areas = {
      { name = "Entrance keep", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "King's Alley", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Witherfang" } },
      { name = "Lordamere Overlook", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "The Baron" } },
      { name = "Burned houses", x = 0.020, y = 0.350, w = 0.465, h = 0.300, bosses = { "Viktor the Vile" } },
      { name = "Market Street", x = 0.515, y = 0.350, w = 0.465, h = 0.300, bosses = { "The Abandoned" } },
      { name = "North-west court", x = 0.020, y = 0.680, w = 0.465, h = 0.300, bosses = { "Bjork" } },
      { name = "Lordaeron Graveyard", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Rath'mael" } },
    },
  },
  Kroldok = {
    areas = {
      { name = "Ogre quarry", x = 0.020, y = 0.020, w = 0.300, h = 0.300, bosses = { "Slavecrusher Grox" } },
      { name = "Compound", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Twilight Commander Zarmok" } },
      { name = "East camp", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Handler Ashka" } },
      { name = "Warlock meadow", x = 0.020, y = 0.350, w = 0.300, h = 0.300 },
      { name = "West terrace", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Nar'gurk" } },
      { name = "Two-span bridge", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Bossman Toof" } },
      { name = "Upper town", x = 0.020, y = 0.680, w = 0.960, h = 0.300, bosses = { "Overseer Mugg" } },
    },
  },
  ExcavationSite = {
    areas = {
      { name = "The Lost Marsh", x = 0.020, y = 0.020, w = 0.300, h = 0.465, bosses = { "Saltspine" } },
      { name = "Stalker's Thicket", x = 0.350, y = 0.020, w = 0.300, h = 0.465, bosses = { "Shadetooth" } },
      { name = "Lost Dig Site", x = 0.680, y = 0.020, w = 0.300, h = 0.465 },
      { name = "Highland Horror's hollow", x = 0.020, y = 0.515, w = 0.300, h = 0.465, bosses = { "Highland Horror" } },
      { name = "Spider path", x = 0.350, y = 0.515, w = 0.300, h = 0.465 },
      { name = "Site of the Guardian", x = 0.680, y = 0.515, w = 0.300, h = 0.465, bosses = { "Relic Guardian" } },
    },
  },
  DrownedCity = {
    areas = {
      { name = "Sunken Hollow", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "East ruins", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Zul'Alai" } },
      { name = "Plaza", x = 0.680, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Deep Archives", x = 0.020, y = 0.350, w = 0.465, h = 0.300, bosses = { "Var'Taka", "Umbra", "Gill" } },
      { name = "Pirate wing", x = 0.515, y = 0.350, w = 0.465, h = 0.300, bosses = { "Captain Dreadrise" } },
      { name = "Deathless Marrow's tomb", x = 0.020, y = 0.680, w = 0.300, h = 0.300, bosses = { "Deathless Marrow" } },
      { name = "Min'loth's coral shrine", x = 0.350, y = 0.680, w = 0.300, h = 0.300, bosses = { "Min'loth the Serpent" } },
      { name = "Atal'Byzal", x = 0.680, y = 0.680, w = 0.300, h = 0.300, bosses = { "Primeval Elemental" } },
    },
  },
  AlcazPrison = {
    areas = {
      { name = "Questioner's room", x = 0.020, y = 0.020, w = 0.300, h = 0.465, bosses = { "The Questioner" } },
      { name = "Naga hall", x = 0.350, y = 0.020, w = 0.300, h = 0.465, bosses = { "Tidemistress Ca'zass" } },
      { name = "Guard room", x = 0.680, y = 0.020, w = 0.300, h = 0.465, bosses = { "Overseer Wrex" } },
      { name = "Katerina's room", x = 0.020, y = 0.515, w = 0.465, h = 0.465, bosses = { "Katerina the Cleaner" } },
      { name = "Zarla's hall", x = 0.515, y = 0.515, w = 0.465, h = 0.465, bosses = { "Blazeroar" } },
    },
  },
  Uldaman = {
    areas = {
      { name = "Hall of the Keepers", x = 0.020, y = 0.020, w = 0.300, h = 0.300, bosses = { "Revelosh" } },
      { name = "Dig Two", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Baelog", "Olaf" } },
      { name = "Map Chamber", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Ironaya" } },
      { name = "Temple Hall", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Ancient Stone Keeper" } },
      { name = "Dig Three", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Galgann Firehammer" } },
      { name = "Stone Vault", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Grimlok" } },
      { name = "Hall of the Crafters", x = 0.020, y = 0.680, w = 0.465, h = 0.300 },
      { name = "Khaz'goroth's Seat", x = 0.515, y = 0.680, w = 0.465, h = 0.300, bosses = { "Archaedas" } },
    },
  },
  WailingCaverns = {
    areas = {
      { name = "Entrance cave", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Central cavern", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Lady Anacondra", "Kresh" } },
      { name = "Pit of Fangs", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Lord Cobrahn" } },
      { name = "Crag of the Everliving", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Lord Pythas" } },
      { name = "Winding Chasm", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Skum", "Deviate Faerie Dragon" } },
      { name = "Upper Crag", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Lord Serpentis", "Verdan the Everliving" } },
      { name = "Dreamer's Rock", x = 0.020, y = 0.680, w = 0.960, h = 0.300, bosses = { "Mutanus the Devourer" } },
    },
  },
  ZulFarrak = {
    areas = {
      { name = "Entrance canyon", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Road north-east", x = 0.350, y = 0.020, w = 0.300, h = 0.300, bosses = { "Zerillis" } },
      { name = "Theka's court", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Theka the Martyr" } },
      { name = "Antu'sul's basin", x = 0.020, y = 0.350, w = 0.300, h = 0.300, bosses = { "Antu'sul" } },
      { name = "Graveyard", x = 0.350, y = 0.350, w = 0.300, h = 0.300, bosses = { "Witch Doctor Zum'rah" } },
      { name = "Pyramid", x = 0.680, y = 0.350, w = 0.300, h = 0.300, bosses = { "Nekrum Gutchewer", "Shadowpriest Sezz'ziz" } },
      { name = "Ukorz's hill", x = 0.020, y = 0.680, w = 0.300, h = 0.300, bosses = { "Chief Ukorz Sandscalp" } },
      { name = "Sacred pool", x = 0.350, y = 0.680, w = 0.300, h = 0.300, bosses = { "Hydromancer Velratha", "Gahz'rilla", "Dustwraith" } },
      { name = "Lower city", x = 0.680, y = 0.680, w = 0.300, h = 0.300, bosses = { "Sandarr Dunereaver" } },
    },
  },
  Dalaran = {
    areas = {
      { name = "Cantrips & Crows", x = 0.020, y = 0.020, w = 0.300, h = 0.217 },
      { name = "The Underbelly", x = 0.350, y = 0.020, w = 0.300, h = 0.217, bosses = { "Atrexis the Grave Knight" } },
      { name = "Sewer exit", x = 0.680, y = 0.020, w = 0.300, h = 0.217 },
      { name = "Violet Hold", x = 0.020, y = 0.268, w = 0.300, h = 0.217, bosses = { "Mana Devourer" } },
      { name = "Krasus' Landing", x = 0.350, y = 0.268, w = 0.300, h = 0.217, bosses = { "Arcane Anomaly" } },
      { name = "Runeweaver Square", x = 0.680, y = 0.268, w = 0.300, h = 0.217, bosses = { "Fel Ancient" } },
      { name = "Path of Renewal", x = 0.020, y = 0.515, w = 0.300, h = 0.217, bosses = { "Arcanic Enigma" } },
      { name = "Magus Commerce Exchange", x = 0.350, y = 0.515, w = 0.300, h = 0.217, bosses = { "Unstable Sentinel" } },
      { name = "Violet Citadel", x = 0.680, y = 0.515, w = 0.300, h = 0.217 },
      { name = "Violet Chamber", x = 0.020, y = 0.762, w = 0.960, h = 0.217, bosses = { "Shade of the Archmage" } },
    },
  },
  ScarletMonasteryGraveyard = {
    areas = {
      { name = "Chamber of Atonement", x = 0.020, y = 0.020, w = 0.300, h = 0.960, bosses = { "Interrogator Vishas" } },
      { name = "Forlorn Cloister", x = 0.350, y = 0.020, w = 0.300, h = 0.960, bosses = { "Azshir the Sleepless", "Fallen Champion", "Ironspine" } },
      { name = "Honor's Tomb", x = 0.680, y = 0.020, w = 0.300, h = 0.960, bosses = { "Bloodmage Thalnos" } },
    },
  },
  ScarletMonasteryLibrary = {
    areas = {
      { name = "Long hall", x = 0.020, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Huntsman's Cloister", x = 0.350, y = 0.020, w = 0.300, h = 0.300 },
      { name = "Houndmaster's kennel", x = 0.680, y = 0.020, w = 0.300, h = 0.300, bosses = { "Houndmaster Loksey" } },
      { name = "Gallery of Treasures", x = 0.020, y = 0.350, w = 0.300, h = 0.300 },
      { name = "Reading rooms", x = 0.350, y = 0.350, w = 0.300, h = 0.300 },
      { name = "Athenaeum", x = 0.680, y = 0.350, w = 0.300, h = 0.300 },
      { name = "Doan's study", x = 0.020, y = 0.680, w = 0.960, h = 0.300, bosses = { "Arcanist Doan" } },
    },
  },
  ScarletMonasteryArmory = {
    areas = {
      { name = "Training Grounds", x = 0.020, y = 0.020, w = 0.300, h = 0.465 },
      { name = "Footman's Armory", x = 0.350, y = 0.020, w = 0.300, h = 0.465 },
      { name = "Crusader's Armory", x = 0.680, y = 0.020, w = 0.300, h = 0.465 },
      { name = "Hall of Champions", x = 0.020, y = 0.515, w = 0.960, h = 0.465, bosses = { "Herod" } },
    },
  },
  ScarletMonasteryCathedral = {
    areas = {
      { name = "Chapel Gardens", x = 0.020, y = 0.020, w = 0.465, h = 0.465 },
      { name = "Crusader's Chapel", x = 0.515, y = 0.020, w = 0.465, h = 0.465, bosses = { "Scarlet Commander Mograine" } },
      { name = "Fairbanks' side room", x = 0.020, y = 0.515, w = 0.465, h = 0.465, bosses = { "High Inquisitor Fairbanks" } },
      { name = "Whitemane's chamber", x = 0.515, y = 0.515, w = 0.465, h = 0.465, bosses = { "High Inquisitor Whitemane" } },
    },
  },
}
