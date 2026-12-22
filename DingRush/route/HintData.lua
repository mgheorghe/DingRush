-- DingRush hand-checked hints (issue #126): where a quest target really stands, in plain words,
-- for the hint row under the where row. Every line here rests on our own evidence only: the positions
-- a character recorded while standing at the target's spawn, together with the subzone the game named
-- there (QuestieDB spawns). Nothing is taken from a third-party guide (#11: the guide-derived lines
-- were dropped). A target with no such evidence has no line here, so the
-- fallbacks in Hints.lua speak (cave, learned inside/outside and door, generated line, subzone).
--
--   npc[npcID] / obj[objectID] = { "text", src = "<our evidence>" }
--   q[questID] = { "text", src = ... }          the quest's objective area (kill, loot, explore)
--   q[questID].objs[i] = { "text", src = ... }  one objective of it, when they differ
--   act[itemID] = { "text", q = questID, obj = i, src = ... }  an item in your bags that must be used (#132): the line
--                    shows for that quest's step while the item is carried and objective i is not done
--
-- Keep a text to one short line (about 50 characters): it is cut with "..." when it doesn't fit.
local _, DR = ...

DR.HintData = {
  npc = {
    [7802] = { "Galvan: STV 50.6, 20.5, between Zul'Gurub and Mosh'Ogg",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    ------------------------------------------------------------ Kharanos (Dun Morogh)
    [1267] = { "In Kharanos, outside the distillery",
      src = "recorded: subzone Kharanos at the spawn, 14 of 17 samples" },
    [1247] = { "Inside the Thunderbrew Distillery, at the inn",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 23 of 37 samples; the NPC is the innkeeper" },
    [1373] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 14 of 15 samples" },
    -- #132: floors and a missing NPC (our own notes from play: the NPC is upstairs / is away for a moment)
    [3597] = { "Top floor of Aldrassil", src = "recorded: seen in play, Nov 2026: the druid trainer stands on the top floor" },
    [3567] = { "Top floor of the Dolanaar inn", src = "recorded: seen in play, Nov 2026: he stands on the top floor" },
    [2150] = { "If he's gone, wait here: he comes back", src = "recorded: seen in play, Nov 2026: he is a frog for a short while after a turn-in" },
    [1226] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 25 of 40 samples" },
    [1229] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 14 of 22 samples" },
    [1228] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 17 of 19 samples" },
    [1232] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 10 of 10 samples" },
    [1234] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 21 of 28 samples" },
  },
  obj = {
    [2555] = { "The Musty Scroll lies on the ground, Dustwallow 31, 66",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    [270] = { "Inside the Thunderbrew Distillery",
      src = "recorded: subzone Thunderbrew Distillery at the spawn, 11 of 12 samples" },
    [672508] = { "Inside the Grizzled Den",
      src = "recorded: subzone The Grizzled Den at the spawn, 37 of 51 samples" },
  },
  q = {
    [6981] = { "Sputtervalve, Ratchet dock (63, 37): pick the shard gossip",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    [611] = { "Catelyn's Blade on the altar N of Grom'gol (20, 23): Gazban",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    [627] = { "Mine the ore in Drywhisker Gorge (84, 31) before taking it",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    [652] = { "Fozruk loops Arathi: wait at the west end (21-25, 43-47)",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    [2759] = { "Galvan: STV 50.6, 20.5, between Zul'Gurub and Mosh'Ogg",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
    [2760] = { "Galvan: STV 50.6, 20.5, between Zul'Gurub and Mosh'Ogg",
      src = "recorded: the owner in play, 16 Dec 2026 (#839)" },
  },
  act = {
    [8049] = { "Right-click the Gnarlpine Necklace to get the jewel", short = "Right-click the necklace for the jewel",
      q = 2459, obj = 2, src = "recorded: seen in play, Nov 2026: the necklace opens into Tallonkai's Jewel" },
  },
}
