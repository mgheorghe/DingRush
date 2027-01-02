-- DingRush (#1570): NPCs who are not there until you do something, and the line that says what. The facts come from
-- the quest's own text (game client) and AllTheThings (MIT), so they are not in HintData.lua (recorded evidence only).
--   [npcID] = { gone = "if they aren't there", short = ..., q = only this quest's step,
--               first = { q = questID, "action line", "hint" } the turn-in that always needs the call, src = ... }
local _, DR = ...

DR.SummonData = {
  [267158] = { gone = "If Jereman isn't there, click the bridge's Crow Effigy", short = "No Jereman? Click the Crow Effigy",
    first = { q = 96931, "Click the Crow Effigy on the bridge", "Then talk to Jereman to turn in" },
    src = "quest text of 96931 (game client); turn-in at Jereman recorded 2 Jan 2027" },
  [208841] = { gone = "Kill orcs for Rhythm of War, then /salute at the altar", q = 84124, src = "ATT, Burning Steppes" },
}
