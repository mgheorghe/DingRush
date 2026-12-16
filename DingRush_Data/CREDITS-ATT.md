# Credits (AllTheThings)

## AllTheThings fill (--with-att)

The quests, NPCs, objects and items that cMaNGOS lacks (Forever's Riverglades, Zephras Isle, Mount Hyjal, Shen'dralas, Darkspear Islands, craftsman's writs, Skyborne starts) are converted by DingRush's tools/att.py from AllTheThings, the work of the AllTheThings contributors.

- Repository: https://github.com/ATTWoWAddon/AllTheThings
- Commit: ec8da4e62316d8f9a26ff6e826e1f56613937228 (2026-12-10)
- Licence: MIT, verbatim in LICENSE-ATT.txt (the whole folder stays GPL-3.0, LICENSE)
- Provenance: ATT's contribution rules accept Wowhead as a source, and Wowhead-derived entries cannot be told apart from in-game ones, so this data is not clean-room. Client data (wago.tools DB2 dumps) is Blizzard's and is not included.
- Forever's dungeon bosses and loot (#30: Hall of Thanes, Ruins of Lordaeron, Excavation Site, Dalaran, Drowned City, Krol'dok, Alcaz, Blackmaw, Shaper's Terrace) and the items ATT stamps as added in Forever on classic bosses go into DingRush_Data/Dungeons.lua (src = att); ATT has no drop chances.
- Not in ATT: turn-in NPCs (a quest from ATT is accepted here and its turn-in is learned live), XP, money, objective counts, NPC levels.
- Remove it by rebuilding without `--with-att`.
