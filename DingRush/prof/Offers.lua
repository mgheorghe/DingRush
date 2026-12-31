-- Craft merchant part 2/2: what trainers and vendors really offer.
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max, huge = math.floor, math.ceil, math.min, math.max, math.huge
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
local NEXT_RANK, LINE, itemName, num = Craft._.NEXT_RANK, Craft._.LINE, Craft._.itemName, Craft._.num
local NF, trainerText, recipeName = Craft._.NF, Craft._.trainerText, Craft._.recipeName
local RECIPE_CLASS, recipeItemIndex = Craft._.RECIPE_CLASS, Craft._.recipeItemIndex
local merchantSlot, classOf, npcOf = Craft._.merchantSlot, Craft._.classOf, Craft._.npcOf

-- What trainers and vendors really offer (#101): the static data was wrong on Forever, so the addon reads TRAINER_SHOW (every
-- service, the user's filters put back) and MERCHANT_SHOW (the recipe items). Account-wide in DingRushDB.offers, by npc:

--     trainers[npc] = {t, name, map, x, y, full, n, services = {{name, sub, type, skill, skillLevel, level, cost, item}}}
--     merchants[npc] = {t, name, map, x, y, full, n, tools, items = {[item] = price}}

-- blocks[npc] = {name, kind = "trainer" | "vendor", t, lacks = {[key] = {name, prof, t, said}}}; full: everything was listed.
-- A want is {key = "rank:<prof>:<cap>" | "spell:<id>" | "item:<id>", name, prof, rank, spell, item}.
-- Craft.Teaches / Craft.Sells: true (seen), false (full read without it, or a block), nil (never read). tools/ingest.py copies blocks.
do
  local OFFER_MAX = 200     -- NPCs kept per kind (newest first)
  local SERVICE_MAX = 400   -- services read per trainer at most
  local MK = {
    UNCONFIRMED_SEC = 300,  -- an unconfirmed trainer counts this much farther than a confirmed one
  }
  Craft.MerchantK = MK
  local RANK_WORD = { [75] = "Apprentice", [150] = "Journeyman", [225] = "Expert", [300] = "Artisan" }
  local STEM = { Blacksmithing = "blacksmith", Leatherworking = "leatherwork", Tailoring = "tailor", Alchemy = "alchem",
    Enchanting = "enchant", Engineering = "engineer", Mining = "min", Herbalism = "herb", Skinning = "skinn",
    Cooking = "cook", ["First Aid"] = "first aid", Fishing = "fish" }
  local FILTERS = { "available", "unavailable", "used" }

  local function peek()
    local o = type(DingRushDB) == "table" and DingRushDB.offers
    return type(o) == "table" and o or nil
  end
  local function store()
    if type(DingRushDB) ~= "table" then return nil end
    local o = peek()
    if not o then o = {}; DingRushDB.offers = o end
    for _, k in ipairs({ "trainers", "merchants", "blocks" }) do if type(o[k]) ~= "table" then o[k] = {} end end
    return o
  end
  local function lower(s) s = DR.Plain(s); return type(s) == "string" and s:lower() or "" end
  local function spellName(id)
    id = num(id)
    if not id then return nil end
    if C_Spell and C_Spell.GetSpellName then
      local ok, v = pcall(C_Spell.GetSpellName, id)
      v = ok and DR.Plain(v) or nil
      if type(v) == "string" and v ~= "" then return v end
    end
    if GetSpellInfo then
      local ok, v = pcall(GetSpellInfo, id)
      v = ok and DR.Plain(v) or nil
      if type(v) == "string" and v ~= "" then return v end
    end
    return nil
  end

  -- Wants
  function Craft.RankWant(prof, cap)
    cap = num(cap)
    if not (prof and cap) then return nil end
    local word = RANK_WORD[cap] or ("rank " .. cap)
    return { key = format("rank:%s:%d", prof, cap), rank = cap, prof = prof, name = word .. " " .. prof }
  end
  -- A recipe (a book entry r with r.id, or a Naowh entry e) to learn at a trainer.
  function Craft.RecipeWant(r, prof)
    if type(r) ~= "table" then return nil end
    local e = type(r.entry) == "table" and r.entry or r
    local spell = num(r.id) or num(e.spell)
    if not spell then return nil end
    local item = num(r.product) or num(e.item)
    local name = r.name or spellName(spell) or (r.entry and recipeName(r)) or itemName(item) -- the trainer lists the spell
    return { key = "spell:" .. spell, spell = spell, item = item, name = name or ("recipe " .. spell), prof = prof, entry = e }
  end
  function Craft.ItemWant(item, name, prof)
    item = num(item)
    if not item then return nil end
    return { key = "item:" .. item, item = item, name = name or itemName(item) or ("item " .. item), prof = prof }
  end

  -- A read's services by lower-case name and item, and their "name sub" texts (built once per read).
  local svcIdx = setmetatable({}, { __mode = "k" })
  local function indexOf(services)
    local ix = svcIdx[services]
    if ix then return ix end
    ix = { names = {}, items = {}, texts = {} }
    for _, s in ipairs(services) do
      if type(s) == "table" then
        local n = lower(s.name)
        if n ~= "" then ix.names[n] = true end
        if num(s.item) then ix.items[num(s.item)] = true end
        ix.texts[#ix.texts + 1] = n .. " " .. lower(s.sub)
      end
    end
    svcIdx[services] = ix
    return ix
  end
  local function offers(services, want)
    local ix = indexOf(services)
    if want.rank then
      local word, stem = RANK_WORD[want.rank], STEM[want.prof]
      if not (word and stem) then return false end
      word = word:lower()
      for _, text in ipairs(ix.texts) do
        if text:find(word, 1, true) and text:find(stem, 1, true) then return true end
      end
      return false
    end
    if want.item and ix.items[want.item] then return true end
    return want.name ~= nil and ix.names[lower(want.name)] == true
  end
    -- #109: one seen service against a want (Mats.lua's rank gate reads a seen trainer's level with it)
  function Craft.ServiceMatches(svc, want)
    if type(svc) ~= "table" or type(want) ~= "table" then return false end
    return offers({ svc }, want)
  end

  local function blockOf(o, npc, key)
    local b = o and type(o.blocks) == "table" and o.blocks[npc]
    local l = type(b) == "table" and type(b.lacks) == "table" and b.lacks[key]
    return type(l) == "table" and l or nil
  end

  function Craft.Teaches(npc, want)
    npc = num(npc)
    if not (npc and type(want) == "table" and want.key) then return nil end
    local o = peek()
    if not o then return nil end
    local tr = type(o.trainers) == "table" and o.trainers[npc]
    if type(tr) == "table" and type(tr.services) == "table" then
      if offers(tr.services, want) then return true end
      if tr.full then return false end
    end
    if blockOf(o, npc, want.key) then return false end
    return nil
  end

  function Craft.Sells(npc, want)
    npc = num(npc)
    if not (npc and type(want) == "table" and want.item) then return nil end
    local o = peek()
    if not o then return nil end
    local m = type(o.merchants) == "table" and o.merchants[npc]
    if type(m) == "table" and type(m.items) == "table" then
      if m.items[want.item] ~= nil then return true end
      if m.full then return false end
    end
    if blockOf(o, npc, want.key) then return false end
    return nil
  end

  -- Naowh's trainer indices for a rank or a recipe ({[npc] = true}), nil when it has none.
  local function staticSet(prof, want)
    local ns = NF()
    local d = ns and type(ns.RecipeData) == "table" and LINE[prof] and ns.RecipeData[LINE[prof]]
    if type(d) ~= "table" or type(d.trainers) ~= "table" then return nil end
    local t
    if want.rank and type(d.ranks) == "table" then
      for _, r in ipairs(d.ranks) do if type(r) == "table" and num(r.cap) == want.rank then t = r.t end end
    elseif want.spell then
      local e = type(want.entry) == "table" and want.entry.t and want.entry or nil
      if not e and type(d.recipes) == "table" then
        for _, r in ipairs(d.recipes) do if type(r) == "table" and num(r.spell) == want.spell then e = r end end
      end
      t = type(e) == "table" and e.t or nil
    end
    if type(t) ~= "table" or #t == 0 then return nil end
    local set
    for _, i in ipairs(t) do
      local row = type(i) == "table" and i or d.trainers[num(i) or 0] -- indices (or the rows themselves)
      local npc = type(row) == "table" and num(row[1])
      if npc then set = set or {}; set[npc] = true end
    end
    return set
  end

  local function subCap(npc)
    local L = DR.Live
    if not (npc and L and L.TrainerCap) then return nil end
    local ok, c = pcall(L.TrainerCap, L, npc)
    return ok and num(c) or nil
  end

    -- The trainers of prof that teach want: list (Craft.Trainers' shape, plus confirmed / fallback), whether one was seen
    -- teaching it, whether the list is rank-aware, how many were seen without it. Memoized per profession and want (#108) while
    -- Craft.gen, the offers and the data stay, at most MEMO.SEC (3 ms a call otherwise). The lists are shared: never change them.
  local tfMemo, tfKey = {}, nil
  local sig = {}
  -- what the trainers seen say (DingRushDB.offers: trainers and blocks), as a number: once a frame, or again after a
  -- read here wrote it (Craft.offersGen)
  Craft.offersGen = 0
  local function offersSig(o, now)
    if sig.t == now and sig.o == o and sig.gen == Craft.offersGen then return sig.v end
    local n, v = 0, 0
    for _, part in ipairs({ "trainers", "blocks" }) do
      for _, r in pairs(type(o) == "table" and type(o[part]) == "table" and o[part] or {}) do
        n = n + 1
        if type(r) == "table" then
          v = v + (tonumber(r.t) or 0) + (tonumber(r.n) or 0)
          if type(r.lacks) == "table" then for _ in pairs(r.lacks) do v = v + 1 end end
        end
      end
    end
    sig.t, sig.o, sig.gen, sig.v = now, o, Craft.offersGen, n .. ":" .. v
    return sig.v
  end
  function Craft.TrainersFor(prof, want)
    if Craft.MEMO.off then return Craft.TrainersForNow(prof, want) end
    local now = GetTime and GetTime() or 0
    local o = peek()
    local k = tostring(Craft.gen) .. "|" .. tostring(o) .. "|" .. offersSig(o, now) .. "|" .. tostring(NF()) .. "|"
      .. tostring(DR.Live and DR.Live.services)
    if k ~= tfKey then tfMemo, tfKey = {}, k end
    local wk = tostring(prof) .. "|" .. (type(want) == "table" and tostring(want.key) or "-")
    local m = tfMemo[wk]
    if m and now - m.t < Craft.MEMO.SEC and now >= m.t then return m[1], m[2], m[3], m[4] end
    local a, b, c, d = Craft.TrainersForNow(prof, want)
    tfMemo[wk] = { a, b, c, d, t = now }
    return a, b, c, d
  end
  function Craft.TrainersForNow(prof, want)
    local all = Craft.Trainers(prof)
    if type(want) ~= "table" or not want.key then return all, false, false, 0 end
    local set = staticSet(prof, want)
    local out, seen, lacking, confirmed = {}, {}, {}, false
    local function add(t, fallback, ok)
      local c = {}
      for k, v in pairs(t) do c[k] = v end
      c.confirmed, c.fallback = ok or nil, fallback or nil
      out[#out + 1] = c
    end
    for _, t in ipairs(all) do
      local saw = t.npc and Craft.Teaches(t.npc, want)
      if saw == false then lacking[t.npc] = true
      elseif saw == true then add(t, false, true); confirmed = true
      else
        local fits
        if set then fits = t.npc ~= nil and set[t.npc] == true
        elseif want.rank then local c = subCap(t.npc); fits = not c or c >= want.rank
        else fits = true end
        if fits then add(t) end
      end
      if t.npc then seen[t.npc] = true end
    end
    -- a trainer seen teaching it that the lists don't have (your faction: you talked to it)
    local o = peek()
    local ids = {}
    for npc in pairs(o and type(o.trainers) == "table" and o.trainers or {}) do ids[#ids + 1] = npc end
    tsort(ids, function(a, b) return (num(a) or 0) < (num(b) or 0) end)
    for _, npc in ipairs(ids) do
      local tr = o.trainers[npc]
      if not seen[npc] and type(tr) == "table" and num(tr.map) and num(tr.x) and num(tr.y) and Craft.Teaches(npc, want) == true then
        add({ kind = "trainer", npc = num(npc), name = tr.name, map = num(tr.map), x = num(tr.x), y = num(tr.y) }, false, true)
        confirmed = true
      end
    end
    if #out == 0 then -- every listed trainer lacks it: the profession's others, unconfirmed
      for _, t in ipairs(all) do
        local c = subCap(t.npc)
        if not (t.npc and lacking[t.npc]) and (not want.rank or not c or c >= want.rank) then add(t, true) end
      end
    end
    local nLack = 0
    for _ in pairs(lacking) do nLack = nLack + 1 end
    return out, confirmed, set ~= nil, nLack
  end

  -- PickSource's nudge: with a trainer seen teaching it, the unconfirmed ones count UNCONFIRMED_SEC farther.
  function Craft.UnconfirmedSec(list, s)
    if type(s) ~= "table" or s.confirmed then return 0 end
    for _, t in ipairs(list or {}) do if type(t) == "table" and t.confirmed then return MK.UNCONFIRMED_SEC end end
    return 0
  end

  -- The row's rank training: {text ("trainer in ~6 quests", "trainer Bengus Deepforge, Ironforge · 2.3 km
  -- away"), pick, want, unconfirmed (hover text or nil)}. The route's TRAIN stop wins unless its NPC was
  -- seen without the rank.
  function Craft.RankTrainer(p, ahead, myLevel)
    local want = Craft.RankWant(p.name, (num(p.max) or 0) + 75)
    if not want then return { text = trainerText(ahead, myLevel) } end
    local list, ok = Craft.TrainersFor(p.name, want)
    local st = type(ahead) == "table" and type(ahead.step) == "table" and ahead.step or nil
    if st and num(st.npc) and Craft.Teaches(num(st.npc), want) == false then ahead = false end
    local res = { want = want, ahead = ahead }
    if type(ahead) == "table" then
      res.text = trainerText(ahead, myLevel)
      res.pick = Craft.PickSource(list, { ahead = ahead, myLevel = myLevel, want = want })
    else
      res.pick = Craft.PickSource(list, { myLevel = myLevel, want = want })
      res.text = res.pick and ("trainer " .. Craft.PickText(res.pick)) or trainerText(ahead, myLevel)
    end
    if not ok then res.unconfirmed = format("Unconfirmed: no trainer seen teaching %s yet", want.name) end
    return res
  end

  ---------------------------------------------------------------- reading the windows
  local function filterOn(v) v = DR.Plain(v); return v == true or v == 1 end

  -- Reads the open trainer: the record above, or nil. The user's filters and collapsed headers are
  -- put back whatever happens.
  function Craft.ReadTrainer()
    if type(GetNumTrainerServices) ~= "function" or type(GetTrainerServiceInfo) ~= "function" then return nil end
    local npc = npcOf("npc")
    local o = npc and store()
    if not o then return nil end
    local GF, SF = GetTrainerServiceTypeFilter, SetTrainerServiceTypeFilter
    local full = true
    local changed = {}
    if type(GF) == "function" and type(SF) == "function" then
      for _, f in ipairs(FILTERS) do
        local okG, v = pcall(GF, f)
        if not (okG and filterOn(v)) then
          if pcall(SF, f, 1) then changed[#changed + 1] = f else full = false end
        end
      end
    end
    local function nServices()
      local okN, n = pcall(GetNumTrainerServices)
      return okN and num(DR.Plain(n)) or 0
    end
    local function info(i)
      local okI, a, b, c, d, e = pcall(GetTrainerServiceInfo, i)
      if not okI then return nil end
      -- #327: the type is the 2nd return on Forever, the 3rd elsewhere (DR.U.trainerService); a header has no rank
      local name, kind, rank = DR.U.trainerService(a, b, c, d, e)
      if not kind and (DR.Plain(b) == "header" or DR.Plain(c) == "header") then kind = "header" end
      return name, rank, kind, DR.Plain(d)
    end
    -- collapsed headers hide their services: expand all, re-collapse those afterwards
    local collapsed = {}
    for i = 1, min(nServices(), SERVICE_MAX) do
      local name, _, kind, expanded = info(i)
      if kind == "header" and (expanded == false or expanded == nil or expanded == 0) then collapsed[#collapsed + 1] = name end
    end
    if #collapsed > 0 then
      local n0 = nServices()
      if type(ExpandTrainerSkillLine) == "function" and pcall(ExpandTrainerSkillLine, 0) then
        if nServices() == n0 then collapsed = {} end -- nothing was hidden: nothing to put back
      else
        full, collapsed = false, {}
      end
    end
    local services = {}
    local okR, err = pcall(function()
      for i = 1, min(nServices(), SERVICE_MAX) do
        local name, sub, kind = info(i)
        if type(name) == "string" and name ~= "" and kind ~= "header" then
          local s = { name = name, sub = type(sub) == "string" and sub ~= "" and sub or nil, type = type(kind) == "string" and kind or nil }
          if type(GetTrainerServiceSkillReq) == "function" then
            local okS, sk, lvl, has = pcall(GetTrainerServiceSkillReq, i)
            sk, lvl = okS and DR.Plain(sk) or nil, okS and num(DR.Plain(lvl)) or nil
            if type(sk) == "string" and sk ~= "" then s.skill, s.skillLevel = sk, lvl end
          end
          if type(GetTrainerServiceLevelReq) == "function" then
            local okL, lv = pcall(GetTrainerServiceLevelReq, i)
            lv = okL and num(DR.Plain(lv)) or nil
            if lv and lv > 0 then s.level = lv end
          end
          if type(GetTrainerServiceCost) == "function" then
            local okC, c = pcall(GetTrainerServiceCost, i)
            s.cost = okC and num(DR.Plain(c)) or nil
          end
          if type(GetTrainerServiceItemLink) == "function" then
            local okK, link = pcall(GetTrainerServiceItemLink, i)
            link = okK and DR.Plain(link) or nil
            s.item = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
          end
          services[#services + 1] = s
        end
      end
    end)
    -- put the user's view back: collapsed headers (from the end, so indices hold), then the filters
    if #collapsed > 0 and type(CollapseTrainerSkillLine) == "function" then
      local want = {}
      for _, n in ipairs(collapsed) do if n then want[n] = true end end
      for i = min(nServices(), SERVICE_MAX), 1, -1 do
        local name, _, kind = info(i)
        if kind == "header" and name and want[name] then pcall(CollapseTrainerSkillLine, i) end
      end
    end
    for _, f in ipairs(changed) do pcall(SF, f, 0) end
    if not okR then DR:Error("craft trainer read", err) return nil end
    local map, px, py = DR.Pos()
    local nm = UnitName and DR.Plain(UnitName("npc"))
    local rec = { t = time(), name = type(nm) == "string" and nm or nil, map = map,
      x = px and floor(px * 10 + 0.5) / 10 or nil, y = py and floor(py * 10 + 0.5) / 10 or nil,
      full = (full and #services > 0) or nil, n = #services, services = services }
    local was = o.trainers[npc]
    if #services == 0 and type(was) == "table" and (num(was.n) or 0) > 0 then return nil end -- #327: an empty read keeps the list
    o.trainers[npc] = rec
    Craft.offersGen = Craft.offersGen + 1 -- #108
    DR.CapKeyed(o.trainers, OFFER_MAX, "t")
    return rec, npc
  end

  -- Runs fn with every merchant item listed (the player's filter put back): fn's pcall ok, true when all were listed, its error
  function Craft.MerchantAll(fn)
    local GF, SF, ALL = GetMerchantFilter, SetMerchantFilter, num(LE_LOOT_FILTER_ALL)
    local full, old = true, nil
    if type(GF) == "function" and type(SF) == "function" and ALL then
      local v = num(DR.U.call(GF))
      if v ~= ALL then
        if pcall(SF, ALL) then old = v else full = false end
      end
    end
    local ok, err = pcall(fn)
    if old then pcall(SF, old) end
    return ok, full, err
  end

  -- Reads the open merchant's recipe items: the record above, or nil.
  function Craft.ReadMerchant()
    if type(GetMerchantNumItems) ~= "function" then return nil end
    local npc = npcOf("npc")
    local o = npc and store()
    if not o then return nil end
    local items, n = {}, 0
    local okR, full, err = Craft.MerchantAll(function()
      local okN, cnt = pcall(GetMerchantNumItems)
      n = okN and num(DR.Plain(cnt)) or 0
      local idx = recipeItemIndex()
      for i = 1, n do
        local id, _, price = merchantSlot(i)
        if id and (idx[id] or classOf(id) == RECIPE_CLASS or (DR.ProfPick and DR.ProfPick.IsTool(id))) then items[id] = price or 0 end
      end
    end)
    if not okR then DR:Error("craft merchant read", err) return nil end
    local map, px, py = DR.Pos()
    local nm = UnitName and DR.Plain(UnitName("npc"))
    local rec = { t = time(), name = type(nm) == "string" and nm or nil, map = map,
      x = px and floor(px * 10 + 0.5) / 10 or nil, y = py and floor(py * 10 + 0.5) / 10 or nil,
      full = (full and n > 0) or nil, tools = true, n = n, items = items } -- tools: the gathering tools are in items (#105)
    o.merchants[npc] = rec
    Craft.offersGen = Craft.offersGen + 1 -- #108
    DR.CapKeyed(o.merchants, OFFER_MAX, "t")
    return rec, npc
  end

  ---------------------------------------------------------------- checking what the row expected here
  local function block(o, npc, kind, name, want)
    Craft.offersGen = Craft.offersGen + 1 -- #108
    o.blocks[npc] = type(o.blocks[npc]) == "table" and o.blocks[npc] or {}
    local b = o.blocks[npc]
    b.name, b.kind, b.t = name or b.name, kind, time()
    b.lacks = type(b.lacks) == "table" and b.lacks or {}
    local l = b.lacks[want.key]
    if type(l) ~= "table" then
      l = { name = want.name, prof = want.prof, rank = want.rank, spell = want.spell, item = want.item }
      b.lacks[want.key] = l
    end
    l.t = time()
    return l
  end
  local function lift(o, npc, key)
    local b = o.blocks[npc]
    if type(b) == "table" and type(b.lacks) == "table" and b.lacks[key] then
      b.lacks[key] = nil
      if not next(b.lacks) then o.blocks[npc] = nil end
      Craft.offersGen = Craft.offersGen + 1 -- #108
    end
  end

  -- Does npc train prof? (Naowh's or QuestieDB's list, its subname, or a service needing the skill)
  local function trainsProf(npc, rec, prof)
    for _, t in ipairs(Craft.Trainers(prof)) do if t.npc == npc then return true end end
    local L = DR.Live
    if L and L.TrainerProfession then
      local ok, tp = pcall(L.TrainerProfession, L, npc)
      if ok and tp == prof then return true end
    end
    for _, s in ipairs(type(rec) == "table" and type(rec.services) == "table" and rec.services or {}) do
      if type(s) == "table" and s.skill == prof then return true end
    end
    return false
  end

  -- Would the lists have sent you here for want? (Naowh's trainers for it, else the subName rank)
  local function expected(npc, prof, want)
    local set = staticSet(prof, want)
    if set then return set[npc] == true end
    if want.rank then local c = subCap(npc); return not c or c >= want.rank end
    return true
  end

  local function advices()
    local side, stops, myLevel = Craft.RouteContext()
    local out = {}
    for _, p in ipairs(Craft.MyProfessions()) do
      if type(p) == "table" and p.name and (num(p.max) or 0) > 0 then
        local ahead = Craft.AheadFor(stops, p.name)
        local ok, adv = pcall(Craft.Advise, Craft, p, side, ahead, myLevel)
        out[#out + 1] = { p = p, adv = ok and type(adv) == "table" and adv or nil, ahead = ahead, myLevel = myLevel }
      end
    end
    return out
  end

  local function resetAdvice()
    Craft.cache = {}
    Craft.MarkKeepDirty()
    Craft.Bump()
    local UI, L = DR.UI, DR.Live
    if UI and UI.ResetProfSources then pcall(UI.ResetProfSources) end
    if L then L.townPlans, L.townNow = {}, {} end
  end

  local function nextTrainer(prof, want, myLevel)
    local list = Craft.TrainersFor(prof, want)
    local pick = Craft.PickSource(list, { myLevel = myLevel, want = want })
    if not pick then return "no other trainer known" end
    return "next: " .. pick.place .. ((pick.src and pick.src.confirmed) and "" or " (unconfirmed)")
  end

  -- After a trainer read: for each profession npc trains, the next rank and the trainer recipes the
  -- row's plan learns. Wants it lacks are blocked (and said once), wants it has lift a block.
  function Craft.CheckTrainer(npc, rec)
    local o = store()
    if not (o and npc and type(rec) == "table") then return {} end
    local said = {}
    local name = rec.name or "This trainer"
    local any = false
    for _, a in ipairs(advices()) do
      local p = a.p
      if trainsProf(npc, rec, p.name) then
        local wants, seenKey = {}, {}
        local function want(w) if w and not seenKey[w.key] then seenKey[w.key] = true; wants[#wants + 1] = w end end
        if NEXT_RANK[p.max] and not Craft.RankSource(p.name, p.max) then want(Craft.RankWant(p.name, p.max + 75)) end
        local adv = a.adv
        for _, c in ipairs(adv and adv.learn or {}) do
          if type(c) == "table" and c.entry and c.entry.source == "trainer" then want(Craft.RecipeWant(c, p.name)) end
        end
        for _, w in ipairs(wants) do
          local has = Craft.Teaches(npc, w)
          if has == false and expected(npc, p.name, w) then
            local l = block(o, npc, "trainer", rec.name, w)
            any = true
            if not l.said then
              l.said = time()
              said[#said + 1] = { want = w, prof = p.name, myLevel = a.myLevel }
            end
          elseif has == true then
            lift(o, npc, w.key)
          end
        end
      end
    end
    if any then resetAdvice() end
    for _, s in ipairs(said) do
      local line = format("%s doesn't teach %s here - %s", name, s.want.name, nextTrainer(s.prof, s.want, s.myLevel))
      if DR.Print then DR.Print(line) end
      s.text = line
    end
    return said
  end

  -- After a merchant read: the patterns and rank books the rows expect from this vendor (the row's
  -- target, the plan's patterns, Naowh's vendor list for them). Same blocks and one-time line.
  function Craft.CheckMerchant(npc, rec)
    local o = store()
    if not (o and npc and type(rec) == "table" and rec.full) then return {} end
    local said, any = {}, false
    local name = rec.name or "This vendor"
    local idx = recipeItemIndex()
    for _, a in ipairs(advices()) do
      local p, adv = a.p, a.adv
      local items, seenItem = {}, {}
      local function add(item, nm, why)
        item = num(item)
        if item and not seenItem[item] then seenItem[item] = true; items[#items + 1] = { item = item, name = nm, why = why } end
      end
      local go = adv and type(adv.go) == "table" and adv.go or nil
      if go and go.kind == "vendor" and go.item then add(go.item, go.what, go.src and num(go.src.npc) == npc) end
      for _, item in ipairs(adv and adv.buy or {}) do add(item) end
      local rs = adv and type(adv.rank) == "table" and adv.rank or nil
      if rs and rs.item then
        local here = false
        for _, s in ipairs(rs.list or {}) do if num(s.npc) == npc then here = true end end
        add(rs.item, format("%s %s (book)", rs.rank, rs.prof), here)
      end
      for _, it in ipairs(items) do
        local here = it.why == true
        local ri = idx[it.item]
        local e = ri and ri.entry
        for _, v in ipairs(type(e) == "table" and type(e.vendors) == "table" and e.vendors or {}) do
          if type(v) == "table" and num(v[1]) == npc then here = true end
        end
        if here then
          local w = Craft.ItemWant(it.item, it.name, p.name)
          local has = Craft.Sells(npc, w)
          if has == false then
            local l = block(o, npc, "vendor", rec.name, w)
            any = true
            if not l.said then
              l.said = time()
              local list = {}
              if type(e) == "table" then
                for _, s in ipairs(Craft.SourceList(e, p.name)) do if s.kind == "vendor" then list[#list + 1] = s end end
              elseif rs then
                list = rs.list or {}
              end
              local keep = {}
              for _, s in ipairs(list) do if num(s.npc) ~= npc and Craft.Sells(s.npc, w) ~= false then keep[#keep + 1] = s end end
              local pick = Craft.PickSource(keep, { myLevel = a.myLevel })
              said[#said + 1] = format("%s doesn't sell %s here - %s", name, w.name,
                pick and ("next: " .. pick.place) or "no other vendor known")
            end
          elseif has == true then
            lift(o, npc, w.key)
          end
        end
      end
    end
    if any then resetAdvice() end
    for _, line in ipairs(said) do if DR.Print then DR.Print(line) end end
    return said
  end

  -- #327: the list fills about 1 s after TRAINER_SHOW: an empty read is repeated at +1 s and +3 s while the window is open
  local trainerWin
  local function readTrainer(win, again)
    if win ~= trainerWin then return end
    local rec, npc = Craft.ReadTrainer()
    if rec and rec.n > 0 then Craft.CheckTrainer(npc, rec) return end
    if again and C_Timer then C_Timer.After(again == 1 and 1 or 2, DR.Safe("craft trainer offer", function() readTrainer(win, again == 1 and 2 or false) end)) end
  end
  DR:On("TRAINER_SHOW", DR.Safe("craft trainer offer", function()
    local win = {}
    trainerWin = win
    readTrainer(win, 1)
  end))
  DR:On("TRAINER_CLOSED", function() trainerWin = nil end)
  DR:On("MERCHANT_SHOW", DR.Safe("craft merchant offer", function()
    if IsInInstance and DR.Plain(IsInInstance()) then return end
    local rec, npc = Craft.ReadMerchant()
    if rec then Craft.CheckMerchant(npc, rec) end
  end))
end
