-- DingRush fishing water (#80): seed spots for the Classic zones with a fishing range, so the fishing row can say
-- where and when to fish before you ever cast there. Fishing merges them with your casts, swims, GatherMate2 pools,
-- the data plugin's pools (new #9: QuestieDB's pool objects, or with new #10 cMaNGOS) and the dock fishing NPCs.

-- Row: { uiMapID (Classic), x, y (0-100), short name, pools, src }. src: "mob" (medians of murloc spawn clusters, no pool data)
-- or "guess" (from the map). Licence: never emit rows from GatherMate2_Data ("All Rights Reserved"); the guides only set zone levels.

local _, DR = ...

DR.FishSeeds = {
  -- Dun Morogh (2)
  { 1426, 69.0, 55.0, "Helm's Bed Lake", "", "guess" },
  { 1426, 34.0, 47.0, "Iceflow Lake", "", "guess" },
  -- Elwynn Forest (8)
  { 1429, 52.0, 67.1, "Crystal Lake", "", "mob" },
  { 1429, 55.4, 66.8, "Crystal Lake", "", "mob" },
  { 1429, 56.7, 63.7, "Crystal Lake", "", "mob" },
  { 1429, 77.7, 44.3, "Stone Cairn Lake, north shore", "", "mob" },
  { 1429, 79.2, 45.3, "Stone Cairn Lake, north shore", "", "mob" },
  { 1429, 79.2, 56.4, "Stone Cairn Lake, south shore", "", "mob" },
  { 1429, 76.7, 82.7, "south-east river", "", "mob" },
  { 1429, 76.8, 85.9, "south-east river", "", "mob" },
}
