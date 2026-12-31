-- The quest log's objectives as every reader should see them: a skill objective with your skill, not the game's count.
local _, DR = ...
local type, tonumber, ipairs, pairs, format, min = type, tonumber, ipairs, pairs, string.format, math.min

-- "first aid" -> "First Aid" (the professions of quest gates, PEN.SKILL)
local names
local function profOf(word)
  if not names then
    local PEN = DR.Replan and DR.Replan.PEN
    if not PEN then return nil end
    names = {}
    for _, p in pairs(PEN.SKILL) do names[p:lower()] = p end
  end
  return names[word]
end

-- your rank in prof, read again when DR.Gen.skills moves (an unread one is asked again each time)
local ranks, ranksAt = {}, nil
local function rankOf(prof)
  local g, f = DR.Gen and DR.Gen.skills, DR.Craft and DR.Craft.ProfRank
  if ranksAt ~= g or ranks.fn ~= f then ranks, ranksAt = { fn = f }, g end
  local r = ranks[prof]
  if r == nil and f then r = tonumber((f(prof))); ranks[prof] = r end
  return r
end

-- [q] = {[i] = {label, prof, target} or false}: the rows read once (in combat a text can read as a secret value)
local seen = {}
local function skillRow(q, i, o)
  local text = DR.Plain(o.text)
  local t = seen[q]
  if type(text) ~= "string" then return t and t[i] or nil end
  if t and t[i] and t[i].text == text then return t[i] end
  local word, target = text:lower():match("raise your (.-) skill to (%d+)")
  local prof = word and profOf(word)
  if not prof then
    if t then t[i] = nil end
    return nil
  end
  if not t then t = {}; seen[q] = t end
  t[i] = { text = text, prof = prof, target = tonumber(target),
    label = text:gsub("^%s*%d+%s*/%s*%d+%s*", ""):gsub(":?%s*%d+%s*/%s*%d+%s*$", "") }
  return t[i]
end

-- C_QuestLog.GetQuestObjectives(q), its "Raise your <profession> skill to N" rows (Camping 101) put right (#1394): the game
-- says 1/1, finished, from the accept on. Here: have = your skill, need = N, skill = the profession; finished with the quest.
function DR.LogObjectives(q)
  local QL = C_QuestLog
  if not (q and QL and QL.GetQuestObjectives) then return nil end
  local objs = QL.GetQuestObjectives(q)
  if type(objs) ~= "table" then return objs end
  local out
  for i, o in ipairs(objs) do
    local r = type(o) == "table" and skillRow(q, i, o)
    if r then
      if not out then
        out = {}
        for k, v in ipairs(objs) do out[k] = v end
      end
      local rank = rankOf(r.prof) or 0
      local fin = QL.IsComplete and DR.Plain(QL.IsComplete(q)) and true or (#objs > 1 and rank >= r.target)
      -- (never N/N before the log says complete: readers take have >= need for done)
      local have = fin and r.target or min(rank, r.target - 1)
      out[i] = { type = o.type, objectID = o.objectID, skill = r.prof, numFulfilled = have, numRequired = r.target,
        finished = fin, text = format("%s: %d/%d", r.label, have, r.target) }
    end
  end
  return out or objs
end

-- #1439: what an objective of the log's type asks. The game files a hand-in or a talk as kill credit ("monster"); only a
-- kill reads "<mob> slain". -> "kill", "deliver" ("... delivered", #1482: "... fulfilled"), "talk" (a friendly NPC that speaks, #839), "do"
-- (any other credit), "loot", "click". A text that can't be read (combat) is a kill.
function DR.ObjectiveKind(typ, text, npc)
  if typ == "item" then return "loot" elseif typ == "object" then return "click" elseif typ ~= "monster" then return "do" end
  local low = type(text) == "string" and text:lower() or nil
  if low and (low:find("delivered", 1, true) or low:find("fulfilled", 1, true)) then return "deliver" end
  local G = DR.Goto
  if npc and G and G.Talkable and G.Talkable(npc) then return "talk" end
  if not low or low:find("slain", 1, true) then return "kill" end
  return "do"
end
-- the same for one of Live's open objectives (its log row and first NPC); nil without a log row
function DR.OpenKind(ob)
  local o = type(ob) == "table" and ob.o
  if type(o) ~= "table" then return nil end
  return DR.ObjectiveKind(DR.Plain(o.type), DR.Plain(o.text), type(ob.npcs) == "table" and ob.npcs[1] or nil)
end
-- the arrow's words to a credit's NPC, where a kill says "Hunt"
DR.CREDIT_TO = { deliver = "Deliver to", talk = "Talk to", ["do"] = "Go to" }

-- The profession, target and your skill of q's one skill objective; nil when it has none or others beside it.
function DR.SkillObjective(q)
  local objs = DR.LogObjectives(q)
  local o = type(objs) == "table" and #objs == 1 and objs[1]
  if type(o) == "table" and o.skill then return o.skill, o.numRequired, o.numFulfilled, o.finished end
  return nil
end
