-- Quest givers QuestieDB places wrong in the game (#857); our offline build fixes its copy in data/curated/npcFixes.lua.
-- drop[npc][UiMap]: that NPC's spawns on that map are not real. via[quest]: the giver appears where that NPC dies.
local _, DR = ...

DR.GiverFix = {
  drop = {
    -- Orthas: not at Ironforge 28.6, 66.7 (owner play 17 Dec, cc0); he is in the Eastern Plaguelands only
    [228619] = { [1455] = true },
  },
  via = {
    -- Oi!: Orthas appears after a Slack-Jawed Ghoul is killed (AllTheThings' quest description, mit)
    [84318] = 228620,
  },
}
