-- Craft, part 7/8 (#153): the merchant's recipes (#54), what trainers and vendors offer (#101).
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max, huge = math.floor, math.ceil, math.min, math.max, math.huge
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
-- #153: the earlier parts' locals (Craft._)
local TIMES, LINE, LINE_NAME, NEXT_RANK = Craft._.TIMES, Craft._.LINE, Craft._.LINE_NAME, Craft._.NEXT_RANK
local num, NF, money, itemName, count = Craft._.num, Craft._.NF, Craft._.money, Craft._.itemName, Craft._.count
local knownSpell, naowhReagents, crafts = Craft._.knownSpell, Craft._.naowhReagents, Craft._.crafts
local trainerText, recipeName, patternName = Craft._.trainerText, Craft._.recipeName, Craft._.patternName
---------------------------------------------------------------------------
-- #54: the merchant's recipes: recorded for planning, the useful one tipped and marked
---------------------------------------------------------------------------
local RECIPE_CLASS = 9
local PLUS_SIZE = 20
local PLUS_COLOR = { 1, 0.82, 0 } -- gold, apart from the purple quest "!" (Marks.lua)

-- recipe item -> {line, entry} over every Naowh skill line (Craft._.recipeItems; Craft.Reset drops it)
local function recipeItemIndex()
  if Craft._.recipeItems then return Craft._.recipeItems end
  local ns = NF()
  local data = ns and type(ns.RecipeData) == "table" and ns.RecipeData
  if not data then return {} end
  local out = {}
  for line, d in pairs(data) do
    if type(d) == "table" and type(d.recipes) == "table" then
      for _, e in ipairs(d.recipes) do
        if type(e) == "table" and num(e.recipe) and e.spell then out[num(e.recipe)] = { line = line, entry = e } end
      end
    end
  end
  Craft._.recipeItems = out
  return out
end

local function merchantSlot(i)
  local id = GetMerchantItemID and num(GetMerchantItemID(i))
  local link = GetMerchantItemLink and DR.Plain(GetMerchantItemLink(i))
  id = id or (type(link) == "string" and tonumber(link:match("item:(%d+)"))) or nil
  local name, price
  if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
    local ok, t = pcall(C_MerchantFrame.GetItemInfo, i)
    if ok and type(t) == "table" then name, price = DR.Plain(t.name), num(t.price) end
  end
  if not name and GetMerchantItemInfo then
    local ok, n, _, pr = pcall(GetMerchantItemInfo, i)
    if ok then name, price = DR.Plain(n), price or num(pr) end
  end
  return id, type(name) == "string" and name or nil, price
end

local function classOf(id)
  local f = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
  if not (f and id) then return nil end
  local ok, _, _, _, _, _, classID = pcall(f, id)
  return ok and num(classID) or nil
end

local function npcOf(unit)
  local g = UnitGUID and DR.Plain(UnitGUID(unit))
  if type(g) ~= "string" then return nil end
  local kind, _, _, _, _, id = strsplit("-", g)
  if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
  return nil
end

-- The recipe of spell in p's book, else one built from Naowh's entry (no scan of p yet).
local function bookRecipe(self, p, spell, entry)
  local book = self:Book(p.name, p.rank)
  for _, r in ipairs(book or {}) do if r.id == spell then return r end end
  local reagents, made = naowhReagents(spell)
  if not (reagents and type(entry) == "table") then return nil end
  return { id = spell, learned = false, reagents = reagents, made = made or 1, product = entry.item,
    yellow = num(entry.yellow), grey = num(entry.grey), skill = num(entry.skill), entry = entry }
end

-- Record what the open merchant sells (DingRushLog.live.merchants[npc].recipes = {[item] = {price, spell, prof, t}}),
-- then tip the most useful recipe you don't know: in the plan, or not grey with mats in the bags.
-- Craft.merchantTip = {text, index, item, spell}; Craft.merchantUseful = {[merchant index] = true} gets the gold "+".
function Craft:ScanMerchant()
  self.merchantUseful, self.merchantTip = {}, nil
  if not GetMerchantNumItems then return end
  local okN, n = pcall(GetMerchantNumItems)
  n = okN and num(n) or 0
  local idx = recipeItemIndex()
  local found = {}
  for i = 1, n do
    local id, name, price = merchantSlot(i)
    local ri = id and idx[id]
    if id and (ri or classOf(id) == RECIPE_CLASS) then
      found[#found + 1] = { index = i, item = id, name = name, price = price, line = ri and ri.line, entry = ri and ri.entry }
    end
  end
  local npc = npcOf("npc")
  if npc and type(DingRushLog) == "table" then
    DingRushLog.live = type(DingRushLog.live) == "table" and DingRushLog.live or {}
    local l = DingRushLog.live
    l.merchants = type(l.merchants) == "table" and l.merchants or {}
    local m = type(l.merchants[npc]) == "table" and l.merchants[npc] or {}
    l.merchants[npc] = m
    if not (m.map and m.x and m.y) then
      local map, px, py = DR.Pos()
      if map and px and py then m.map, m.x, m.y = map, floor(px * 10 + 0.5) / 10, floor(py * 10 + 0.5) / 10 end
      local nm = UnitName and DR.Plain(UnitName("npc"))
      m.name = m.name or (type(nm) == "string" and nm or nil)
      m.t = m.t or time()
    end
    m.recipes = {}
    for _, f in ipairs(found) do
      m.recipes[f.item] = { price = f.price, spell = f.entry and f.entry.spell, prof = f.line and LINE_NAME[f.line], t = time() }
    end
    m.recipesT = time()
  end
    -- #108: MERCHANT_UPDATE comes with every purchase and sale: the same merchant with the same recipes at the same
    -- prices changes nothing the memos rest on (78 ms and 4 MB a fire in the owner's client: every memo again)
  local parts = { tostring(npc) }
  for _, f in ipairs(found) do parts[#parts + 1] = tostring(f.item) .. "=" .. tostring(f.price) end
  local sig = table.concat(parts, ",")
  if sig ~= self.merchantSig then
    self.merchantSig = sig
    self.cache = {}
    Craft.MarkKeepDirty()
    Craft.Bump() -- #183: the merchant's recipes count in every memo
  end
  if #found == 0 then self:PaintMerchant() return end

  local profs = {}
  for _, p in ipairs(Craft.MyProfessions()) do
    if type(p) == "table" and p.name and not Craft.Quiet(p.name) then profs[p.name] = p end -- #109: no tip for a quiet one
  end
  local side, stops, myLevel = Craft.RouteContext()
  local best, bestScore
  for _, f in ipairs(found) do
    local prof = f.line and LINE_NAME[f.line]
    local p = prof and profs[prof]
    local spell = f.entry and f.entry.spell
    if p and (num(p.max) or 0) > 0 and spell and not knownSpell(spell) and count(f.item, true) == 0 then
      local r = bookRecipe(self, p, spell, f.entry)
      if r and not r.learned and next(r.reagents or {}) then
        local ahead = stops and (stops[p.name] or false) or nil
        local okA, adv = pcall(self.Advise, self, p, side, ahead, myLevel)
        adv = okA and type(adv) == "table" and adv or nil
        local inPlan = adv and adv.recipe == spell or false
        for _, c in ipairs(adv and adv.learn or {}) do if c.id == spell then inPlan = true end end
        local errand -- #20: a pattern the plan buys on the way (Supply.lua's errand) is in the plan
        for _, w in ipairs(adv and adv.errands or {}) do if w.spell == spell then inPlan, errand = true, w end end
        local mats = huge
        for item, per in pairs(r.reagents) do mats = min(mats, floor(count(item, false) / per)) end
        if mats == huge then mats = 0 end
        local ch = Craft.Chance(r, p.rank)
        if inPlan or (ch > 0 and mats >= 1) then
          local top = r.grey and min(r.grey, p.max) or p.max
          local nCraft = ch > 0 and min(mats, ceil(crafts(r, p.rank, top))) or 0
          local pname = f.name or patternName(r, p.name)
          local head = format("Buy %s here%s", pname, (f.price or 0) > 0 and (" (" .. money(f.price) .. ")") or "")
          local text
          if nCraft >= 1 then
            local k = p.rank
            for _ = 1, nCraft do k = k + Craft.Chance(r, floor(k)) end
            text = format("%s -> %s %s%d with what you carry (to %d)", head, Craft.Verb(p.name), TIMES, nCraft,
              min(floor(k), p.max))
          elseif errand and DR.Supply and DR.Supply.PatternWhy then
            text = head .. " -> " .. DR.Supply.PatternWhy(errand, true)
          elseif ch > 0 then
            text = format("%s -> skill-ups to %d", head, top)
          else
            text = format("%s -> skill-ups from %d", head, r.skill or p.rank)
          end
          self.merchantUseful[f.index] = true
          local s = (inPlan and 1000 or 0) + nCraft
          if not bestScore or s > bestScore then
            best, bestScore = { text = text, index = f.index, item = f.item, spell = spell, prof = p.name }, s
          end
        end
      end
    end
  end
  self.merchantTip = best
  if best and DR.Advice then DR:Advice("buy", "recipe:" .. tostring(best.item), best.text, { item = best.item }) end
  self:PaintMerchant()
  local UI = DR.UI
  if UI and UI.RepaintBags then pcall(UI.RepaintBags, UI) end
end

-- The tip row's click (the UI): buy the tipped recipe, when the slot still holds it.
function Craft:BuyMerchantTip()
  local t = self.merchantTip
  if not (t and BuyMerchantItem) then return false end
  local id = merchantSlot(t.index)
  if id ~= t.item then return false end
  local ok = pcall(BuyMerchantItem, t.index, 1)
  if ok and DR.RecUI then DR:RecUI("buy", t.item) end
  return ok
end

local plus = setmetatable({}, { __mode = "k" }) -- merchant item button -> {holder, fs}
Craft.plusMarks = plus

function Craft.PaintPlus(button, on)
  if not button then return end
  local m = plus[button]
  if not on then
    if m then m.holder:Hide() end
    return
  end
  if not m then
    local holder = CreateFrame("Frame", nil, button)
    holder:SetAllPoints(button)
    if button.GetFrameLevel and holder.SetFrameLevel then holder:SetFrameLevel((button:GetFrameLevel() or 0) + 6) end
    if holder.EnableMouse then holder:EnableMouse(false) end
    local fs = holder:CreateFontString(nil, "OVERLAY")
    local font = (STANDARD_TEXT_FONT and STANDARD_TEXT_FONT ~= "") and STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF"
    fs:SetFont(font, PLUS_SIZE, "THICKOUTLINE")
    fs:SetTextColor(PLUS_COLOR[1], PLUS_COLOR[2], PLUS_COLOR[3], 1)
    if fs.SetShadowColor then fs:SetShadowColor(0, 0, 0, 1); fs:SetShadowOffset(1, -1) end
    fs:SetText("+")
    fs:SetPoint("TOPRIGHT", holder, "TOPRIGHT", -2, -1)
    m = { holder = holder, fs = fs }
    plus[button] = m
  end
  m.holder:Show()
end

function Craft.PlusShown(button)
  local m = button and plus[button]
  return m ~= nil and m.holder:IsShown() and true or false
end

-- The gold "+" on the merchant tab's slots of Craft.merchantUseful; none on the buyback tab.
function Craft:PaintMerchant()
  local mf = _G.MerchantFrame
  if not mf then return end
  local useful = self.merchantUseful or {}
  local buyback = mf.selectedTab == 2
  local perPage = MERCHANT_ITEMS_PER_PAGE or 10
  local page = num(mf.page) or 1
  for i = 1, max(perPage, 12) do
    local button = _G["MerchantItem" .. i .. "ItemButton"]
    if button then Craft.PaintPlus(button, not buyback and i <= perPage and useful[(page - 1) * perPage + i] or false) end
  end
end

do
  local function scan() Craft:ScanMerchant() end
  DR:On("MERCHANT_SHOW", DR.Safe("craft merchant", scan))
  DR:On("MERCHANT_UPDATE", DR.Safe("craft merchant", scan))
  DR:On("MERCHANT_CLOSED", DR.Safe("craft merchant", function()
    Craft.merchantTip, Craft.merchantUseful, Craft.merchantSig = nil, {}, nil
    Craft.MarkKeepDirty()
    Craft:PaintMerchant()
  end))
  DR:On("PLAYER_LOGIN", DR.Safe("craft merchant hook", function()
    if Craft.merchantHooked or not hooksecurefunc then return end
    Craft.merchantHooked = true
    local paint = DR.Safe("craft merchant paint", function() Craft:PaintMerchant() end)
    if _G.MerchantFrame_UpdateMerchantInfo then hooksecurefunc("MerchantFrame_UpdateMerchantInfo", paint) end
    if _G.MerchantFrame_UpdateBuybackInfo then hooksecurefunc("MerchantFrame_UpdateBuybackInfo", paint) end
  end))
end

Craft._.RECIPE_CLASS, Craft._.recipeItemIndex = RECIPE_CLASS, recipeItemIndex
Craft._.merchantSlot, Craft._.classOf, Craft._.npcOf = merchantSlot, classOf, npcOf
