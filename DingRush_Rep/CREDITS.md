# Credits

RepData.lua (the reputation each quest rewards and each kill gives) comes from cMaNGOS classic-db (https://github.com/cmangos/classic-db, GPL-3.0, by the CMaNGOS team and contributors): quest_template and creature_onkill_reputation, read through tools/rep_data.py. The quest values are then corrected to what WoW Forever gives: the client's own reward tiers, and the gains measured in play (data/curated/quest_rep.json).

QuestPayData.lua (the money and the gear each quest rewards) comes from the same cMaNGOS classic-db (quest_template), the money corrected by recorded turn-ins, written by tools/quest_pay_lua.py.

ClosedQuests.lua (the quests Forever has not opened: quest ids and the raid each needs) is worked out from the same cMaNGOS classic-db (the quest lines, what they ask for and where it stands) and from which quests are switched off in AllTheThings' Forever files (https://github.com/ATTWoWAddon/AllTheThings, MIT), written by tools/closed_quests_lua.py.
