-- DingRush setup, part 2: the setup items of the NEXT card (professions, trainers, patterns, bank alt).
local _, DR = ...
local Setup = DR.Setup
local min, format, tonumber, tostring = math.min, string.format, tonumber, tostring
local type, pairs, ipairs, pcall = type, pairs, ipairs, pcall
local K, WHY, nav, clock = Setup._.K, Setup._.WHY, Setup._.nav, Setup._.clock
local here, myLevel, classToken, faction = Setup._.here, Setup._.myLevel, Setup._.classToken, Setup._.faction
local fmtYd, nearest, trainersOf, classTrainers = Setup._.fmtYd, Setup._.nearest, Setup._.trainersOf, Setup._.classTrainers
local mastersFor, patternVendors = Setup._.mastersFor, Setup._.patternVendors

-- The list
local function knownProfs()
  local L = DR.Live
  local out = {}
  for _, p in ipairs(L and type(L.profs) == "table" and L.profs or {}) do
    if type(p) == "table" and p.name and (tonumber(p.max) or 1) > 0 then out[p.name] = p end
  end
  return out
end

local function finish(it, w, nearAlt)
  it.when = w
  if not it.npc then it.npc = w and w.npc or nearAlt end
  return it
end

-- When the route gets to one of cands, else the nearest of them: when, npc, yards (no route stop).
local function locate(cands, opts)
  local w = Setup.When(cands, opts)
  if w then return w, w.npc, nil end
  local me = here()
  local c, d = nil, nil
  if me then c, d = nearest(cands, me) end
  return nil, c or cands[1], d
end

local function whenOr(w, d, place)
  local t = Setup.WhenText(w, "quest")
  if t then return t end
  if d then return fmtYd(d) .. " away" end
  return "not on the route yet"
end

-- One plain line and its shorter forms; the hover.
local function shape(it, label, where, whenTxt)
  it.text = format("|cffffd060%s:|r %s, %s", label, where, whenTxt)
  local short = Setup.ShortWhen(whenTxt)
  it.short = { format("|cffffd060%s:|r %s, %s", label, where, short), format("|cffffd060%s:|r %s", label, short) }
  local c = it.npc
  it.title = c and format("%s: %s%s", label, tostring(c.name or "?"), ((" (" .. Setup.ZonePlace(c) .. ")"):gsub(" %(%)$", ""))) or label
  local tips = { { title = it.title } }
  if it.why then tips[#tips + 1] = it.why end
  if it.when and it.when.step and not it.when.here then
    local s = it.when.step
    local name = s.q and (s.name or (DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(s.q))) or s.name
    local lbl = DR.UI and DR.UI.TYPE_LABEL and DR.UI.TYPE_LABEL[s.type] or s.type
    tips[#tips + 1] = { "On the way", (format("%s %s", tostring(lbl), tostring(name or "")):gsub("%s+$", "")) }
  end
  tips[#tips + 1] = { "When", whenTxt }
  tips[#tips + 1] = "|cff8cbfffClick or right-click: Do this now|r"
  it.tips = tips
  return it
end

local function learnItem(name, why)
  local cands = trainersOf(name)
  if #cands == 0 then return nil end
  local P = DR.ProfPick
  local w, c, d = locate(cands, { minLevel = P and P.MIN_LEVEL or 5 })
  local it = finish({ key = "learn:" .. name, kind = "learn", prof = name, label = name, why = why, pin = "trainer" }, w, c)
  it.head = format("Learn %s: %s", name, tostring(it.npc and it.npc.name or "trainer"))
  it.act = format("Talk to %s: learn %s", tostring(it.npc and it.npc.name or "the trainer"), name)
  return shape(it, name, Setup.Place(it.npc) .. " trainer", whenOr(w, d))
end

local DUE_WHY = { gold = "short of gold for them", skipped = "you skipped them at this level",
  declined = "you left the trainer without them at this level",
  soon = "after the next level" }
local function classItem(level)
  local T = DR.Train
  if not T then return nil end
  local okC, nNow = pcall(T.Count, T, level)
  nNow = okC and tonumber(nNow) or nil
  local isClass = function(s) local ok, v = pcall(T.IsClassStep, T, s) return ok and v end
  local at
  if nNow and nNow > 0 then at = level else
    local okN, L = pcall(T.NextLevel, T, level)
    at = okN and tonumber(L) or nil
  end
  local cands, need = {}, T.NeedLevel and T.NeedLevel(at or level)
  for _, n in ipairs(classTrainers()) do -- #473
    if not T.Teaches or T.Teaches(n.id, need) then cands[#cands + 1] = n end
  end
  -- a class TRAIN step on the route is the visit (the planner's or #129's node)
  local w = Setup.When(cands, { minLevel = at, pred = isClass })
  if not (w or at) then return nil end
  local c, d = w and w.npc, nil
  if not c then
    local me = here()
    if me then c, d = nearest(cands, me) end
  end
  if not c then return nil end
  local it = finish({ key = "train:class", kind = "train", label = "Class trainer", pin = "trainer" }, w, c)
  if at and at > level then it.why = format("new spells at level %d", at)
  elseif nNow and nNow > 0 then
    -- (new #125: Train:DueNow, as the route's TRAIN node and the town errand read it)
    local okD, due, whyNot = pcall(T.DueNow, T, level)
    local n = okD and type(due) == "table" and tonumber(due.n) or nNow
    it.why = format("%d new spell%s to learn now", n, n == 1 and "" or "s")
    if okD and not due and DUE_WHY[whyNot] then it.why = it.why .. " (" .. DUE_WHY[whyNot] .. ")" end
  end
  it.head = format("Class trainer: %s", tostring(it.npc.name or "trainer"))
  it.act = format("Talk to %s: train your spells", tostring(it.npc.name or "the trainer"))
  local whenTxt = whenOr(w, d)
  if not w and at and at > level then whenTxt = format("at level %d", at) end
  -- #323: the trainer by name, then the place ("Class trainer: <name>, <place>"), never a building alone
  local where = it.npc.name and format("%s, %s", tostring(it.npc.name), Setup.Place(it.npc)) or Setup.Place(it.npc)
  return shape(it, "Class trainer", where, whenTxt)
end

-- new #132: a weapon trainer row only with a reason: (a) the route holds the weapon-master stop (Nodes.Weapon priced a
-- quest reward, a vendor's or auction weapon, or one in your bags as worth the fee and time), or (b) a weapon in your
-- bags (Nodes.WeaponWant) whose fee fits your spare money. The UI never scans the item database.
local function weaponItem(level)
  local Nd = DR.Nodes
  if not Nd then return nil end
  local seen = DingRushLog and type(DingRushLog.setupSeen) == "table" and DingRushLog.setupSeen.weapon
  local pred = function(s) return s.type == "TRAIN" and s.node == "weapon" end
  -- (a plain scan for the weapon-master step first: Setup.When's walk asks Nav:Satisfied, and a MAIL step there asks
  -- the bank alt's list, so it walks only when the route has one)
  local routed = false
  local steps = DR.Nav and DR.Nav.route and DR.Nav.steps
  for _, s in ipairs(type(steps) == "table" and steps or {}) do
    if type(s) == "table" and pred(s) then routed = true break end
  end
  local w, c, d, step
  if routed then
    local all = mastersFor(nil)
    if #all == 0 then return nil end
    w, c, d = locate(all, { pred = pred })
    step = w and type(w.step) == "table" and pred(w.step) and w.step or nil
  end
  local reason, why, skill
  if step then
    skill = step.skill
    local sk = tostring(skill or "the weapon skill")
    local qn = step.quest and DR.Nav and DR.Nav.QuestName and DR.Nav.QuestName(step.quest) or nil
    local item = type(step.title) == "string" and step.title:match(" for (.+)$") or nil
    if step.src == "quest" then reason = format("train %s for the reward from %s", sk, tostring(qn or "the quest"))
    elseif step.src == "bag" then reason = format("train %s: you carry %s", sk, tostring(item or "a weapon for it"))
    else reason = format("train %s for %s", sk, tostring(item or "the weapon you buy")) end
    why = type(step.note) == "string" and step.note or nil
  else
    if level >= K.MAX_LEVEL or seen or not Nd.WeaponWant then return nil end
    local ok, want = pcall(Nd.WeaponWant)
    if not (ok and type(want) == "table") then return nil end
    skill = want.skill or (Nd.WEAPON and Nd.WEAPON[want.sub] and Nd.WEAPON[want.sub][2])
    if not skill then return nil end
    local fee = Nd.WeaponFee and tonumber(Nd.WeaponFee(skill)) or nil
    local spare = DR.Spendable and tonumber(DR.Spendable()) or nil
    if not (fee and spare and fee <= spare) then return nil end -- (can't afford it, or unknown: nothing to say)
    local cands = mastersFor(want.sub)
    if #cands == 0 then return nil end
    local me = here()
    if me then c, d = nearest(cands, me) end -- (no route walk: the master nearest you)
    c = c or cands[1]
    reason = format("train %s: you carry %s", skill, tostring(want.name or "a weapon for it"))
    why = format("learn %s: %s", skill, tostring(want.name or "the weapon in your bags"))
  end
  local it = finish({ key = "train:weapon", kind = "weapon", label = "Weapon trainer", pin = "trainer" }, w, c)
  if not it.npc then return nil end
  it.why = why
  it.head = format("Weapon trainer: %s", tostring(it.npc.name or "weapon master"))
  it.act = format("Talk to %s: %s", tostring(it.npc.name or "the weapon master"), skill and ("learn " .. skill) or "learn weapon skills")
  return shape(it, "Weapon trainer", reason .. " (" .. Setup.Place(it.npc) .. ")", whenOr(w, d))
end

-- "Picking up Pattern: X at Vayn Moongaze (Zephras Isle, Windrunner Village) in ~10 objectives (~25 min)"
-- for a pattern whose vendor is by a stop on the route (nil otherwise); w: Setup.When's answer.
function Setup.PatternText(pname, c, w)
  if type(c) ~= "table" or type(w) ~= "table" then return nil end
  local place = Setup.ZonePlace(c)
  local whenTxt = Setup.WhenText(w, "objective")
  local at = format("Picking up %s at %s%s", tostring(pname), tostring(c.name or "the vendor"), place ~= "" and (" (" .. place .. ")") or "")
  return at .. " " .. whenTxt
end

-- The fold stop of a pattern vendor c (a source {npc, name, map, x, y}): Setup.When over that one NPC.
function Setup.PatternWhen(c)
  if type(c) ~= "table" or not (c.map and c.x and c.y) then return nil end
  return Setup.When({ { id = c.npc or c.id, name = c.name, map = c.map, x = c.x, y = c.y } }, {})
end

-- "On the way: with Turn in [10] X" for the hover of a pattern pickup
function Setup.FoldNote(w)
  local s = type(w) == "table" and w.step
  if type(s) ~= "table" then return nil end
  local N = DR.Nav
  local name = s.q and (s.name or (N and N.QuestName and N.QuestName(s.q))) or s.name
  local lbl = DR.UI and DR.UI.TYPE_LABEL and DR.UI.TYPE_LABEL[s.type] or s.type
  return (format("Folded into the stop: %s %s", tostring(lbl), tostring(name or "")):gsub("%s+$", ""))
end

-- The pattern buys the router folds into a stop (Supply.patterns, #20), at any level; K.PATTERN_ROWS at most.
local function patternItems()
  local S = DR.Supply
  local out = {}
  for _, e in ipairs(S and type(S.patterns) == "table" and S.patterns or {}) do
    if #out >= K.PATTERN_ROWS then break end
    local cands = patternVendors(e)
    local w = Setup.When(cands, {})
    if w and w.npc then
      local pname = tostring(e.name or "pattern")
      local it = { key = "pattern:" .. tostring(e.item), kind = "pattern", item = e.item, label = pname, npc = w.npc,
        when = w, pin = "vendor", why = S.PatternWhy and S.PatternWhy(e) or nil }
      it.head = format("Buy %s: %s", pname, tostring(w.npc.name or "vendor"))
      it.act = format("Talk to %s: buy %s", tostring(w.npc.name or "the vendor"), pname)
      it.text = "|cffffd060" .. Setup.PatternText(pname, w.npc, w) .. "|r"
      local whenTxt = Setup.WhenText(w, "objective")
      it.short = { format("|cffffd060Picking up %s at %s %s|r", pname, tostring(w.npc.name or "the vendor"), whenTxt),
        format("|cffffd060Picking up %s %s|r", pname, Setup.ShortWhen(whenTxt)) }
      it.title = format("%s: %s (%s)", pname, tostring(w.npc.name or "?"), Setup.ZonePlace(w.npc))
      it.tips = { { title = it.title } }
      if it.why then it.tips[#it.tips + 1] = it.why end
      local fold = Setup.FoldNote(w)
      if fold then it.tips[#it.tips + 1] = fold end
      it.tips[#it.tips + 1] = { "When", whenTxt }
      it.tips[#it.tips + 1] = "|cff8cbfffClick or right-click: Do this now|r"
      out[#out + 1] = it
    end
  end
  return out
end

-- #172: the bank alt rows (DR.Bank, in Live). No bank alt for this realm and faction: "park a level-1 alt at a city
-- mailbox" (#174: or pick one of the alts you have), with a menu; on a main with held items due: "On Testbank: mail
-- Copper Ore x20 to Testchar". No NPC and no route stop: not "Do this now" items (their own menu).
function Setup.BankItems()
  local B = DR.Bank
  local out = {}
  if not (B and B.Alt) then return out end
  local alt = B:Alt()
  local alts = B.Alts and B:Alts() or {}
  if not alt and #alts > 0 then
    -- #174: alts exist but none qualifies for the automatic pick (all are your level or higher): one row asks
    if B:Quiet() or myLevel() < K.BANK_LEVEL then return out end
    local names = {}
    for i, e in ipairs(alts) do if i <= 3 then names[#names + 1] = e.name end end
    local who = #names == 1 and names[1] or (table.concat(names, ", ", 1, #names - 1) .. " or " .. names[#names])
    if #alts > 3 then who = format("%s or %d more", table.concat(names, ", "), #alts - 3) end
    local it = { key = "bank:choose", kind = "bankalt", label = "Bank alt" }
    it.text = format("|cffffd060Bank alt:|r use %s - click", who)
    it.short = { it.text, "|cffffd060Bank alt:|r pick one - click" }
    it.title = "Bank alt: pick one of your characters"
    it.tips = { { title = it.title },
      "You have other characters here, but none is lower than the one you play, so none is picked by itself.",
      "Pick one: your characters then mail it what a later level or skill needs and what sells better on the auction house.",
      "|cff8cbfffClick or right-click: pick the bank alt|r" }
    it.menu = {}
    local keys = {}
    for _, e in ipairs(alts) do
      -- #1258: the setting keeps the name tag; a second character of one name gets its own menu key
      local key = "alt:" .. e.name
      if keys[key] then key = "alt:" .. tostring(e.to) end
      keys[key] = true
      it.menu[#it.menu + 1] = { key = key, text = B.AltLine(e), func = function() B:SetAlt(B.Full(e.name, e.tag)) end }
    end
    it.menu[#it.menu + 1] = { key = "settings", text = "Open the Bags and alts settings", func = function() if DR.Settings then DR.Settings.OpenPage("bags") end end }
    it.menu[#it.menu + 1] = { key = "quiet", text = "Don't suggest it again", func = function() B:Quiet(true) end }
    out[#out + 1] = it
    return out
  end
  if not alt then
    -- from K.BANK_LEVEL (the first levels' bags hold what they loot), and only when one would help: items it would hold
    -- or sell, or bags nearly full
    if B:Quiet() or myLevel() < K.BANK_LEVEL then return out end
    local okW, n, free = pcall(B.WouldTake, B)
    if not okW then DR:Error("setup bank", n) return out end
    n, free = tonumber(n) or 0, tonumber(free)
    if n == 0 and not (free and free <= K.BANK_FREE) then return out end
    local it = { key = "bank:suggest", kind = "bankalt", label = "Bank alt", n = n }
    it.text = "|cffffd060Bank alt:|r park a level-1 alt at a city mailbox, then set it in Settings > Bags and alts"
    it.short = { "|cffffd060Bank alt:|r park a level-1 alt at a city mailbox", "|cffffd060Bank alt:|r create one" }
    it.title = "Bank alt: create one"
    it.tips = { { title = it.title },
      "Make a level-1 character on this realm and faction and park it by a city mailbox and auction house.",
      "Your characters then mail it what a later level or skill needs (it comes back when the plan gets there) and what sells better on the auction house, so the bags stay free for loot.",
      n > 0 and format("It would take %d item%s from your bags now.", n, n == 1 and "" or "s") or "Your bags are nearly full.",
      "Set its name in Settings > Bags and alts or /dr bank <name>. Every letter and every auction is your click.",
      "|cff8cbfffClick or right-click: set it up|r" }
    it.menu = {
      { key = "settings", text = "Open the Bags and alts settings", func = function() if DR.Settings then DR.Settings.OpenPage("bags") end end },
      { key = "me", text = "This character is my bank alt", func = function() B:SetAlt(B.Full(B.Me(), B.Tag())) end },
      { key = "quiet", text = "Don't suggest it again", func = function() B:Quiet(true) end },
    }
    out[#out + 1] = it
    return out
  end
  if B:IsBankAlt() then return out end
  local okD, text, why, due = pcall(B.DueText, B)
  if not okD then DR:Error("setup bank", text) return out end
  if text then
    local it = { key = "bank:back", kind = "bankback", label = "Bank alt" }
    it.text = "|cffffd060" .. text:gsub(": ", ":|r ", 1) .. (why and why ~= "" and (" (" .. why .. ")") or "")
    it.short = { "|cffffd060" .. text:gsub(": ", ":|r ", 1) }
    it.title = text
    local tips = { { title = "Held on " .. tostring(alt) } }
    for _, e in ipairs(due or {}) do
      tips[#tips + 1] = { format("%s%s", tostring(e.name or ("item " .. tostring(e.id))), (tonumber(e.n) or 1) > 1 and (" x" .. e.n) or ""),
        tostring(e.dueWhy or e.why or "") }
    end
    tips[#tips + 1] = format("Log in %s at the mailbox: its panel has the Mail button.", tostring(alt))
    it.tips = tips
    it.menu = {
      { key = "back", text = "They are back in my bags", func = function()
        for _, e in ipairs(due or {}) do e.state, e.backT = "back", time() end
        if B.Changed then B.Changed() end
      end },
    }
    out[#out + 1] = it
  end
  return out
end

-- Every setup item, soonest first (no route stop: last): {key, kind, label, npc, when, text, short, tips, title, head,
-- act, pin, prof, item, why, menu, order}. Cached K.CACHE_SEC per step, route and level.
function Setup:Items()
  local N = DR.Nav
  local n = nav()
  local now = clock()
  local level = myLevel()
  local c = self.cache
  local sig = format("%s:%s:%s:%d", tostring(n and n.step), tostring(N and N.steps and #N.steps), tostring(N and N.route), level)
  if c and now - c.t < K.CACHE_SEC and c.sig == sig then return c.list end
  local list = {}
  local function add(it) if type(it) == "table" and it.text then list[#list + 1] = it end end
  if level < K.MAX_LEVEL then
    -- (new #125: the class trainer first, so on a tie, both here or both on one step, it comes before a profession)
    local okT, ct = pcall(classItem, level)
    if okT then add(ct) else DR:Error("setup class trainer", ct) end
    local P = DR.ProfPick
    local okL, learn = false, nil
    if P and P.ToLearn then okL, learn = pcall(P.ToLearn, DR.Live and DR.Live.profs, classToken(), level) end
    for _, e in ipairs(okL and type(learn) == "table" and learn or {}) do
      local ok, it = pcall(learnItem, e.prof, e.why or WHY[e.prof])
      if ok then add(it) else DR:Error("setup learn", it) end
    end
  end
  local okW, wt = pcall(weaponItem, level)
  if okW then add(wt) else DR:Error("setup weapon trainer", wt) end
  local okP, pats = pcall(patternItems)
  if okP then for _, it in ipairs(pats) do add(it) end else DR:Error("setup patterns", pats) end
  for k, it in ipairs(list) do it.order = k end
  table.sort(list, function(a, b)
    local ta, tb = a.when and a.when.t, b.when and b.when.t
    if ta and tb and ta ~= tb then return ta < tb end
    if (ta ~= nil) ~= (tb ~= nil) then return ta ~= nil end
    return a.order < b.order
  end)
  -- #172: the bank alt rows go in where the card shows them (the last visible row at the latest)
  local okB, bank = pcall(Setup.BankItems)
  if okB then
    for _, it in ipairs(bank) do table.insert(list, min(#list + 1, K.ROWS), it) end
  else
    DR:Error("setup bank", bank)
  end
  -- a learn item listed now: when it is learned, the professions pane shows its row (UI.ProfWhy)
  self.listed = self.listed or {}
  for _, it in ipairs(list) do if it.kind == "learn" then self.listed[it.prof] = true end end
  self.cache = { t = now, sig = sig, list = list }
  return list
end

-- The rows for the NEXT card: the items minus the one that is NOW, at most K.ROWS.
function Setup:Rows()
  local out = {}
  local p = self.promoted
  local ok, items = pcall(self.Items, self)
  if not ok then DR:Error("setup items", items) return out end
  for _, it in ipairs(items) do
    if #out >= K.ROWS then break end
    if not (p and p.key == it.key) then out[#out + 1] = it end
  end
  return out
end

-- A learn item that became a profession (Live.profs): the pane shows its row for K.LEARNED_SEC.
function Setup:Learned(now)
  now = now or clock()
  local out = {}
  local have = knownProfs()
  self.learnedT = self.learnedT or {}
  for name in pairs(self.listed or {}) do
    if have[name] then
      self.learnedT[name] = self.learnedT[name] or now
      self.listed[name] = nil
    end
  end
  for name, t in pairs(self.learnedT) do
    if now - t < K.LEARNED_SEC then out[name] = true else self.learnedT[name] = nil end
  end
  return out
end

Setup._.knownProfs = knownProfs
