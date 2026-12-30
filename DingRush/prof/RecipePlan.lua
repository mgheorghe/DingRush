-- The public API for other addons (#1288, SPEC.md "Public API"): DingRush.API, plans to go and get a profession recipe.
-- A plan is a one-step plan code (route/nav/PlanCode.lua), saved in the Plans list like one the player adds there.
local _, DR = ...
local Craft = DR.Craft
local API = { VERSION = 1 }
DR.API = API

local format, tonumber, tostring, type, ipairs, pairs = string.format, tonumber, tostring, type, ipairs, pairs
local num, money, itemName, knownSpell = DR.U.num, Craft.Money, Craft.ItemName, Craft._.knownSpell
local forMe, patternName = Craft._.forMe, Craft._.patternName

-- The recipe: { id, prof, entry (Naowh's, else what the caller gave), product, learned }
local function recipe(spell, item)
  local r = { id = spell }
  for prof in pairs(Craft._.LINE) do
    local e = Craft.NaowhEntry(prof, spell)
    if e then r.prof, r.entry, r.product = prof, e, num(e.item) end
  end
  for prof, book in pairs(type(DingRushLog.recipes) == "table" and DingRushLog.recipes or {}) do
    local rec = type(book) == "table" and type(book.recipes) == "table" and book.recipes[spell]
    if type(rec) == "table" then
      r.prof, r.name, r.product = r.prof or prof, rec.name, r.product or num(rec.product)
      r.learned = rec.learned ~= false
    end
  end
  r.learned = r.learned or knownSpell(spell)
  r.entry = r.entry or (item and { spell = spell, recipe = item }) or nil
  r.item = r.entry and num(r.entry.recipe) or item
  return r
end

-- The trainers and vendors that stand somewhere: DingRush's recipe sources, then its vendors of the recipe item
local function sellers(r)
  local out = {}
  for _, s in ipairs(Craft.SourceList(r.entry, r.prof)) do
    if (s.kind == "trainer" or s.kind == "vendor") and s.map and s.x and s.y then out[#out + 1] = s end
  end
  local find = DR.Setup and DR.Setup._ and DR.Setup._.patternVendors
  if #out == 0 and r.item and find then
    local want = Craft.ItemWant(r.item)
    for _, v in ipairs(find({ item = r.item })) do
      if Craft.Sells(num(v.id), want) ~= false then
        out[#out + 1] = { kind = "vendor", npc = num(v.id), name = v.name, map = v.map, x = v.x, y = v.y }
      end
    end
  end
  return out
end

-- The auctioneer on this map, else the capital's of your side with the least travel; nil when none is known
local function auctioneer()
  local M = DR.Market
  if not (M and M.Auctioneer) then return nil end
  local map, x, y = DR.Pos()
  local here = map and x and y and { map = map, x = x, y = y } or nil
  local best, bestSec = map and M.Auctioneer(map, here), nil
  if best then return best end
  for city, side in pairs(M.CAP_SIDE or {}) do
    local au = forMe(side) and M.Auctioneer(city, here)
    local sec = au and (here and DR.Only.LegSec(here, au, true) or 0)
    if sec and (not bestSec or sec < bestSec) then best, bestSec = au, sec end
  end
  return best
end

local function questStep(e)
  for _, q in ipairs(type(e.quests) == "table" and e.quests or {}) do
    local id = type(q) == "table" and forMe(q.side) and num(q.id)
    local name = id and DR.Nav.QuestName(id)
    if name and DR.Goto.QuestDefs(id, "objective") then return { t = "quest", q = id }, "quest " .. name end
  end
end

local function sellerStep(r, name)
  local list = sellers(r)
  if #list == 0 then return nil end
  local pick = Craft.PickSource(list, { item = r.item })
  local s = pick and pick.src
  if not (s and s.map and s.x and s.y) then return nil end
  local step = { npc = s.npc, map = s.map, x = s.x, y = s.y }
  if s.kind == "trainer" then
    local need, have = num(r.entry.skill), Craft.ProfRank(r.prof)
    if not have then return nil, "you do not have " .. tostring(r.prof) end
    if need and have < need then return nil, format("the trainer teaches it at %s %d, you have %d", r.prof, need, have) end
    step.t, step.name, step.prof, step.text = "train", s.name, r.prof, "learn " .. name
  else
    step.t, step.item, step.n, step.name, step.text = "buy", r.item, 1, name, "buy it, then use it to learn the recipe"
    if not r.item then return nil end
  end
  return step, Craft.SourceText(s)
end

-- The plan's one step and where it leads; nil and why
local function find(r, name)
  local step, text = sellerStep(r, name)
  if step then return step, text end
  local why = text
  step, text = questStep(r.entry)
  if step then return step, text end
  local price = r.item and Craft.AHPrice(r.item)
  if price then
    local au = auctioneer()
    if au then
      return { t = "buy", item = r.item, n = 1, from = "ah", name = name, map = au.map, x = au.x, y = au.y,
        text = "buy it on the auction house, then use it to learn the recipe" }, "auction house (" .. money(price) .. ")"
    end
  end
  local src = table.concat(Craft.Sources(r), ", ")
  return nil, why or (src ~= "" and "no route: " .. src) or "DingRush knows no source for this recipe"
end

-- -> the recipe, its plan's name, step and text; or nil and why. Changes nothing.
local function look(spell, item)
  spell, item = tonumber(spell), tonumber(item)
  if not spell then return nil, "no recipe given" end
  if type(DingRushLog) ~= "table" then return nil, "DingRush is not ready yet" end
  local r = recipe(spell, item)
  if r.learned then return nil, "you know this recipe" end
  if not r.entry then return nil, "DingRush does not know this recipe" end
  local name = patternName(r, r.prof)
  if r.item and DR.Nav._.itemCount(r.item) > 0 then return nil, name .. " is in your bags: use it" end
  local step, text = find(r, name)
  if not step then return nil, text end
  return r, name, step, text
end

-- The saved plan of the recipe, by its mark (a renamed plan keeps it): index, entry
local function saved(spell)
  for i, p in ipairs(DR.PlanCode.Saved()) do if p.recipe == spell then return i, p end end
end

local function busy()
  local D = DR.Dungeon
  return DR.Only.Active() or (D and D.Active and D:Active()) or false
end

local function plan(spell, item)
  local r, name, step, text = look(spell, item)
  if not r then return false, name end
  local PC = DR.PlanCode
  local _, had = saved(r.id)
  if had and DR.Plans.Runs("custom:" .. had.name) then return true, "already your plan: " .. text end
  if had then name = had.name
  elseif PC.Find(name) then name = format("%s (%d)", name, r.id) end -- (never over a plan of the player's own)
  local v = { v = PC.VERSION, name = name, order = "router", steps = { step } }
  local code, why = PC.Encode(v)
  local i
  if code then i, why = PC.Save(name, code) end
  if not i then return false, tostring(why) end
  PC.Saved()[i].recipe = r.id
  if busy() then return true, format("saved as %s, another plan is on: choose it in DingRush's Plans. %s", name, text) end
  local n
  n, why = PC.RunSaved(i)
  if not n then return false, tostring(why) end
  return true, "plan started: " .. text
end

local function guarded(what, fn, ...)
  local ok, a, b = pcall(fn, ...)
  if ok then return a, b end
  DR:Error("api " .. what, a)
  return false, "DingRush had an error"
end

-- Can DingRush lead you to the recipe? -> true and where ("vendor X, Winterspring (2g 20s)"), or false and why.
-- recipeItem: the plans or pattern item, nil when a trainer teaches it. No side effects.
function API.CanRouteRecipe(spellID, recipeItem)
  return guarded("CanRouteRecipe", function()
    local r, why, _, text = look(spellID, recipeItem)
    if r then return true, text end
    return false, why
  end)
end

-- Save the plan to get the recipe and start it; with another plan on, only save it. Same arguments and returns.
function API.RecipePlan(spellID, recipeItem)
  return guarded("RecipePlan", plan, spellID, recipeItem)
end
