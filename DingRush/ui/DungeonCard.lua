-- The dungeon stop card (#1225): when NOW is a dungeon step, its kind, size and key, what your plans need in there,
-- the other log quests of the dungeon and the stops after it. UI.DungeonCardLines builds the words (also for #1237).
local _, DR = ...
local UI = DR.UI
local format, tonumber, tostring, type, ipairs, pcall = string.format, tonumber, tostring, type, ipairs, pcall
local concat, floor = table.concat, math.floor
local DOT = UI._.DOT

local K = { NEEDS = 3, AFTER = 4, GROUP = 5 } -- needs and next stops shown; a dungeon above GROUP players is a raid group
UI.DUNGEON_CARD = K
local min = math.min
local groupLines
local HEAD, GREY = "|cffffd200", "|cff9a9a9a"
local RAN = "|cffff8000"

local function data() local d = _G.DingRushDungeons; return type(d) == "table" and d or nil end

local function dbName(db, id)
  local t = DR.Data.DB(db)
  if not (t and t.Get) then return nil end
  local ok, v = pcall(t.Get, id, "name")
  return ok and type(v) == "string" and v ~= "" and v or nil
end

local partyOf, partySet
local function partyLoot(item)
  local list = data() and data().party
  if type(list) ~= "table" then return false end
  if partyOf ~= list then
    partyOf, partySet = list, {}
    for _, id in ipairs(list) do partySet[id] = true end
  end
  return partySet[item] == true
end

local function count(item, bank)
  local f = (C_Item and C_Item.GetItemCount) or GetItemCount
  return f and tonumber(DR.Plain(f(item, bank))) or 0
end

local function kindLine(m, e, step)
  local t = { m.kind == "raid" and "Raid" or "Dungeon" }
  if m.size then
    local many = m.kind == "dungeon" and m.size > K.GROUP and " (a raid group)" or ""
    t[#t + 1] = format("up to %d players%s", m.size, many)
  end
  local inside = m.inside
  local map = e and e.map or step.map
  if inside then t[#t + 1] = "the door is inside " .. inside
  elseif map and C_Map and C_Map.GetMapInfo then
    local info = C_Map.GetMapInfo(map)
    if info and info.name then t[#t + 1] = "the door is in " .. info.name end
  end
  return { text = concat(t, DOT), short = { concat(t, DOT, 1, m.size and 2 or 1), t[1] } }
end

-- where the dungeon's key is, and what to know when it is not with you
local function keyPlace(m)
  local k = m.key
  local where, tip
  if count(k.item) > 0 then where = "in your bags"
  elseif count(k.item, true) > 0 then where = "in your bank"
  else
    where = m.kind == "raid" and "not in your bags" or "one player in the group needs it" -- (#1237: a raid's is yours)
    local done = DR.Dungeon and DR.Dungeon._ and DR.Dungeon._.questDone
    for _, q in ipairs(done and k.q or {}) do
      if done(q) then tip = "You handed in its quest, but the key is not with you." end
    end
  end
  return where, tip
end

-- #1325: the side or wing to enter by, its gate and its key; a side the data can't tell names them all
local function sideLine(key, m, at)
  local d = DR.Sides.Of(key)
  local list, words, brief, locked = {}, {}, {}, false
  for _, i in ipairs(at or {}) do list[#list + 1] = d.sides[i] end
  local known = #list > 0
  if not known then list = d.sides end
  for i, s in ipairs(list) do
    words[i], brief[i] = s.name .. " by the " .. s.gate, s.name
    locked = locked or s.key ~= nil
  end
  local where, tip
  if locked then where, tip = keyPlace(m) end
  local tail = DOT .. (locked and (m.key.name .. " " .. where) or "no key needed")
  local head = known and "Enter: " or "Either way in: "
  local tips = { { title = known and "Where to go in" or "Its ways in" } }
  for i, s in ipairs(list) do
    tips[#tips + 1] = format("%s (%.1f, %.1f)%s", words[i], s.x, s.y, s.key and (", needs the " .. m.key.name) or ", no key")
  end
  tips[#tips + 1] = tip
  local sep = known and ", then " or ", "
  return { text = head .. concat(words, sep) .. tail, short = { head .. concat(brief, sep) .. tail, head .. concat(brief, sep) }, tip = tips }
end

local function keyLine(m)
  local k = m.key
  if not k then return nil end
  local short = (k.word or "Key") .. ": " .. k.name
  local head = short .. (k.part and (", " .. k.part) or "")
  local where, tip = keyPlace(m)
  return { text = head .. DOT .. where, short = { short .. DOT .. where, short },
    tip = { { title = head }, where, tip } }
end

local function ordinal(n)
  local s = (n % 100 >= 11 and n % 100 <= 13) and "th" or ({ "st", "nd", "rd" })[n % 10] or "th"
  return n .. s
end

-- A boss's name and place in the run by the dungeon's kill order (rares not counted), nil for no boss of it.
local function boss(e, npc)
  local at, total, found = 0, 0, nil
  for _, b in ipairs(type(e and e.bosses) == "table" and e.bosses or {}) do
    if not b.rare then total = total + 1 end
    if b.npc == npc then found, at = b, b.rare and 0 or total end
  end
  if not found then return nil end
  local place = found.rare and "a rare boss" or (at == total and "the last boss" or format("%s of %d", ordinal(at), total))
  return found.name, place
end

-- the names of the plans a need is for, from the pool's who
local function planNames(need)
  local Pool, out, seen = DR.PlanPool, {}, {}
  local P = type(need.who) == "table" and Pool and Pool.Get and Pool.Get()
  for _, w in ipairs(P and need.who or {}) do
    local p = w.pid and Pool.Plan(P, w.pid)
    if p and not seen[p.name] then seen[p.name] = true; out[#out + 1] = p.name end
  end
  return #out > 0 and concat(out, ", ") or nil
end

-- a need of your log's quests only is none of your plans'
local function logOnly(need)
  if type(need.who) ~= "table" or #need.who == 0 then return false end
  for _, w in ipairs(need.who) do if not w.log then return false end end
  return true
end

local function needLines(out, e, m, need, plan, key, alone)
  local who, place
  local npc, object = tonumber(need.npc), tonumber(need.object)
  if npc then
    who, place = boss(e, npc)
    who = who or (m.npcs and m.npcs[npc]) or dbName("NpcDB", npc) or ("creature " .. npc)
  elseif object then who = dbName("ObjectDB", object) or ("object " .. object)
  elseif tonumber(need.item) then who = DR.Dungeon.ItemName(tonumber(need.item)) or ("item " .. need.item) -- (#1236: many drop it)
  elseif tonumber(need.q) then who = DR.Nav.QuestName(tonumber(need.q)) or ("quest " .. need.q)
  else return end
  local head = (need.t == "talk" and "Talk to " or "") .. who .. (place and (", " .. place) or "")
  local item = tonumber(need.item)
  local what
  if item and not (npc or object) then
    if (tonumber(need.n) or 1) > 1 then head = need.n .. "x " .. head end
    item = nil
  end
  if item then
    local n = tonumber(need.n) or 1
    what = (n > 1 and (n .. "x ") or "") .. tostring(DR.Dungeon.ItemName(item))
  end
  out[#out + 1] = { text = head .. (what and (": " .. what) or ""), short = what and { who .. ": " .. what, what } or { who },
    tip = { { title = head }, what } }
  local side = DR.Sides.NeedText(key, need)
  local q = tonumber(need.q)
  local hint = q and DR.Hints.Own({ type = "COMPLETE", q = q })
  local tip = out[#out].tip
  tip[#tip + 1] = side
  tip[#tip + 1] = hint
  if hint and alone then out[#out + 1] = { text = hint, tip = tip } end -- (what to do there, when there is room)
  local sub = { side }
  if DR.PlanGroup.NeedDone(need) then sub[#sub + 1] = "done" end
  local name = need.plan or planNames(need) or plan
  if type(name) == "string" and name ~= "" then sub[#sub + 1] = "for " .. name end
  if item and partyLoot(item) then sub[#sub + 1] = "everyone on the quest loots one" end
  if #sub > 0 then
    out[#out + 1] = { text = GREY .. concat(sub, DOT) .. "|r", short = { GREY .. sub[1] .. "|r" } }
  end
end

-- #1233: whether the run waits for a group, the button, and what is left to do alone
function groupLines(out, key, m)
  local G = DR.PlanGroup
  local mine = G.Key() == key
  local size = m.size and format("%sup to %d players", DOT, m.size) or ""
  out[#out + 1] = { text = mine and "Your group is ready" or ("Needs a group" .. size) }
  local word = mine and "[No group after all]" or "[I have a group]"
  out[#out + 1] = { text = "|cff8cbfff" .. word .. "|r", click = { key = key, off = mine } }
  local stops, sec, names = G.Meanwhile()
  if stops > 0 then
    local text = format("Meanwhile: %d solo step%s%s", stops, stops == 1 and "" or "s",
      sec and (", " .. DR.Plans.Minutes(sec)) or "")
    local tip = { { title = "Left to do alone" } }
    for i = 1, min(#names, 8) do tip[#tip + 1] = names[i] end
    out[#out + 1] = { text = GREY .. text .. "|r", tip = tip }
  end
end

local function logLine(Nav, key, needs)
  local D = DR.Dungeon
  if not (D and D.LogQuestsFor) then return nil end
  local planned, names = {}, {}
  for _, n in ipairs(needs) do if tonumber(n.q) then planned[tonumber(n.q)] = true end end
  local ok, list = pcall(D.LogQuestsFor, key)
  for _, q in ipairs(ok and list or {}) do
    if not planned[q] then
      local side = DR.Sides.QuestText(key, q)
      names[#names + 1] = tostring(Nav.QuestName(q) or ("quest " .. q)) .. (side and (" (" .. side .. ")") or "")
    end
  end
  if #names == 0 then return nil end
  local tip = { { title = "Also in your log here" } }
  for _, n in ipairs(names) do tip[#tip + 1] = n end
  local more = #names > 1 and (DOT .. "+" .. (#names - 1) .. " more") or ""
  return { text = concat(names, DOT), tip = tip,
    short = { names[1] .. more, format("%d quest%s", #names, #names == 1 and "" or "s") } }
end

-- a next stop in a few words
local function stopWords(Nav, st)
  if st.type == "HEARTH" then return "Hearthstone to " .. tostring(st.to or "your inn") end
  local who = st.npc and dbName("NpcDB", st.npc)
  if (st.type == "ACCEPT" or st.type == "TURNIN") and who then return who end
  if st.name then return tostring(st.name) end
  if st.q then return tostring(Nav.QuestName(st.q) or ("quest " .. st.q)) end
  local _, what = Nav:StepTitle(st)
  return what and tostring(what) or nil
end

local function afterLine(Nav, at)
  local words = {}
  for j = (at or #Nav.steps) + 1, #Nav.steps do
    local st = Nav.steps[j]
    local okS, sat = pcall(Nav.Satisfied, Nav, st, false, j)
    if not st.dprep and not (okS and sat) then
      local w = stopWords(Nav, st)
      if w and w ~= words[#words] then words[#words + 1] = w end
      if #words >= K.AFTER then break end
    end
  end
  if #words == 0 then return nil end
  local tip = { { title = "After this dungeon" } }
  for _, w in ipairs(words) do tip[#tip + 1] = w end
  return { text = concat(words, ", "), tip = tip, short = { concat(words, ", ", 1, floor((#words + 1) / 2)), words[1] } }
end

-- The card of dungeon step `step` (at: its place in Nav.steps; plan: the name a need without its own `plan` goes by):
-- {key, name, kind, where = line, lines = { {text, short, tip}, ... }}, nil for a step of no known dungeon.
function UI.DungeonCardLines(Nav, step, at, plan)
  local D, all = DR.Dungeon, data()
  if not (D and all and type(all.maps) == "table" and type(step) == "table") then return nil end
  local key = step.key
  if not key and D.Find and step.name then
    local fe = D.Find(step.name)
    fe = fe or DR.PlanCode.Dungeon(step.name) -- (#1237: a raid)
    key = fe and fe.key
  end
  local m = key and all.maps[key]
  if not m then return nil end
  local e = D.Entry and D.Entry(key)
  local needs = {}
  for _, n in ipairs(type(step.needs) == "table" and step.needs or {}) do
    if not logOnly(n) then needs[#needs + 1] = n end
  end
  local lines = {}
  local sides = DR.Sides.Of(key) and DR.Sides.Step(key, needs)
  local k = DR.Sides.Of(key) and sideLine(key, m, sides) or keyLine(m)
  if k then lines[#lines + 1] = k end
  if step.lpOnly then groupLines(lines, key, m) end
  if #needs > 0 then
    lines[#lines + 1] = { text = HEAD .. "YOUR PLANS NEED HERE|r" }
    for i, n in ipairs(needs) do
      if i > K.NEEDS then
        lines[#lines + 1] = { text = GREY .. format("+%d more", #needs - K.NEEDS) .. "|r" }
        break
      end
      needLines(lines, e, m, n, plan, key, #needs == 1)
    end
  end
  local log = logLine(Nav, key, needs)
  if log then
    lines[#lines + 1] = { text = HEAD .. "ALSO IN YOUR LOG HERE|r" .. GREY .. DOT .. "optional|r" }
    lines[#lines + 1] = log
  end
  local after = afterLine(Nav, at)
  if after then
    lines[#lines + 1] = { text = HEAD .. "AFTER|r" }
    lines[#lines + 1] = after
  end
  return { key = key, name = (step.name or m.name) .. DR.Sides.Title(key, sides), kind = m.kind, where = kindLine(m, e, step), lines = lines }
end

-- The hook of UI.BuildRows: the card's rows on the NOW card while NOW is a dungeon step (a ride keeps its title).
function UI.DungeonCardRows(rows, Nav, n, errand, s)
  if rows.profCard or type(s) ~= "table" or s.type ~= "DUNGEON" or s.dprep or (errand and errand.kind ~= "ride") then return end
  local R = DingRushLog and DingRushLog.lpOnly
  local ok, card = pcall(UI.DungeonCardLines, Nav, s, Nav.steps[n.step] == s and n.step or nil, R and R.name)
  if not ok then DR:Error("ui dungeon card", card) return end
  if not card then return end
  local lines = card.lines
  if errand then
    table.insert(lines, 1, card.where)
  else
    UI.ClearObjectiveRows(rows)
    rows.title, rows.risk, rows.short.title = RAN .. "[Dungeon]|r " .. tostring(card.name), "", nil
    if card.kind == "raid" then rows.title = RAN .. "[Raid]|r " .. tostring(card.name) end
    if rows.where ~= "" then rows.tips.where = { { title = rows.where } } end
    rows.where, rows.short.where, rows.whereHead = card.where.text, card.where.short, nil
    if not (UI.DungeonSummary and UI.DungeonSummary(s)) then -- dungeon mode's live quest states stay (#175)
      rows.what, rows.short.what, rows.tips.what = "", nil, nil
    end
  end
  rows.dungeonCard, rows.dcClick = card.key, {}
  for i, key in ipairs(UI.DC_ROWS) do
    local l = lines[i]
    rows.dcClick[key] = l and l.click
    rows[key] = l and l.text or ""
    rows.short[key], rows.tips[key] = l and l.short, l and l.tip
  end
end

-- A card row's click (ui/Create.lua): the button rows only
function UI:DungeonCardClick(key)
  local c = self.last and self.last.dcClick and self.last.dcClick[key]
  if not c then return end
  DR.PlanGroup.Command(c.off and "off" or c.key)
  self:Refresh()
end
