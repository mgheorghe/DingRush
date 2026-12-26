-- The bank alt (#172): a level-1 alt at a city mailbox and AH, per world and faction (bank.alts[Bank.Key()], else the profile's mail.to).
-- Part 1/3: the Bank table, keys, the roster. Every send and post is the player's click (tests/test_v156_protected.py).
local _, DR = ...
local Live = DR.Live
local format, tonumber, tostring, type, pairs, ipairs = string.format, tonumber, tostring, type, pairs, ipairs
-- the earlier parts' locals
local itemFull = Live._.itemFull
do
  local Bank = { K = {
    POSTAGE = 30,        -- copper per item mailed
    GEAR_LEVELS = 2,     -- a piece for this many levels ahead or more is held (sooner: it waits in the bags)
    QUEST_LEVELS = 2,    -- a quest this many levels ahead or more: its item is held
    QUEST_STEPS = 40,    -- ... or one this far down the route
    DUE_LEVELS = 1,      -- a held piece or quest item is due this many levels before it is needed
    DUE_SKILL = 10,      -- held mats are due this many skill points before the recipe
    CACHE_SEC = 5,
    LEDGER_MAX = 300,    -- entries kept per realm and faction (the oldest finished ones go first)
    SEND_ROWS = 6, AH_ROWS = 6, ARRIVED_ROWS = 6,
  } }
  DR.Bank = Bank
  Bank._ = {}
  local K = Bank.K

  local function plainv(v) if DR.Plain then return DR.Plain(v) end return v end
  local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
  local function money(c) local N = DR.Nav return (N and N.FmtMoney and N.FmtMoney(c)) or (tostring(c) .. "c") end
  local function itemCount(id)
    local f = (C_Item and C_Item.GetItemCount) or GetItemCount
    if not (f and id) then return 0 end
    local ok, n = pcall(f, id)
    n = ok and tonumber(plainv(n)) or 0
    return n or 0
  end
  local myLevel = DR.U.level
  local function nameOf(id, link)
    local n = type(link) == "string" and link:match("%[(.-)%]") or nil
    if n then return n end
    n = itemFull(id)
    if n then return n end
    if C_Item and C_Item.GetItemNameByID then
      local ok, v = pcall(C_Item.GetItemNameByID, id)
      if ok and type(v) == "string" then return v end
    end
    return "item " .. tostring(id)
  end
  Bank.ItemName = nameOf

  -- What a letter says: {long, mid, short}, e.g. "Mail Copper Bar x6, Silver Bar +3 more to Testalt"; items = {{id, link, count}}, largest stack first.
  function Bank.MailPhrase(items, to)
    local order, by = {}, {}
    for _, it in ipairs(type(items) == "table" and items or {}) do
      local id = it.itemID or it.id
      local k = id or it.name or it.link or (#order + 1)
      local g = by[k]
      if not g then
        g = { id = id, link = it.link, name = it.name, n = 0 }
        by[k] = g
        order[#order + 1] = g
      end
      g.n = g.n + (tonumber(it.count or it.n) or 1)
    end
    for i, g in ipairs(order) do g.i = i end
    table.sort(order, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.i < b.i end)
    local function label(g)
      local nm = g.name or nameOf(g.id, g.link)
      return g.n > 1 and format("%s x%d", nm, g.n) or nm
    end
    local tail = (to and to ~= "") and (" to " .. tostring(to)) or ""
    local n = #order
    local long, mid
    if n == 0 then
      long = "Mail nothing" .. tail
      mid = long
    elseif n == 1 then
      long = "Mail " .. label(order[1]) .. tail
      mid = long
    elseif n == 2 then
      long = format("Mail %s, %s%s", label(order[1]), label(order[2]), tail)
      mid = format("Mail %s +1 more%s", label(order[1]), tail)
    else
      long = format("Mail %s, %s +%d more%s", label(order[1]), label(order[2]), n - 2, tail)
      mid = format("Mail %s +%d more%s", label(order[1]), n - 1, tail)
    end
    return { long, mid, format("Mail %d item%s%s", n, n == 1 and "" or "s", tail) }
  end

  -- A character name as the game writes it ("testbank" -> "Testbank"), without "-Realm"; nil when empty.
  function Bank.Norm(name)
    local n = trim(name):gsub("%-.*$", "")
    if n == "" then return nil end
    -- the first letter up, the rest down (only an ASCII first letter changes)
    return n:sub(1, 1):upper() .. n:sub(2):lower()
  end

  function Bank.Me() return Bank.Norm(plainv(UnitName and UnitName("player"))) or "?" end

  -- On WoW Forever GetRealmName() is a per-character name tag, not the world; the world is the number in the player GUID (#174).
  local function myTag()
    local ck = DR.CharKey and DR.CharKey() or ""
    return tostring(ck):match("^[^-]*%-(.*)$") or ""
  end
  local function guidWorld()
    if not UnitGUID then return nil end
    local ok, g = pcall(UnitGUID, "player")
    g = ok and plainv(g) or nil
    return type(g) == "string" and g:match("^Player%-(%d+)%-") or nil
  end
  function Bank.World() return guidWorld() or myTag() end

  local function myFaction()
    local ok, f = pcall(function() return UnitFactionGroup and UnitFactionGroup("player") end)
    f = ok and plainv(f) or nil
    return type(f) == "string" and f or nil
  end

  -- "<world>-<faction>": the bank alt and the ledger are per world and faction (mail stays inside them).
  function Bank.Key()
    return format("%s-%s", Bank.World(), tostring(myFaction() or "?"))
  end

  -- #1257: a character is its name and its name tag (Forever's second name): four may share the first. nil: tag not known.
  function Bank.Tag() local t = myTag() return t ~= "" and t or nil end
  -- "name-Tag" -> Name, Tag (nil without one)
  function Bank.Split(addr)
    local s = trim(addr)
    return Bank.Norm(s), s:match("%-(.+)$")
  end
  -- Is (name, tag) this character? An entry saved without a tag matches by its name.
  function Bank.IsMe(name, tag)
    local mine = Bank.Tag()
    return name == Bank.Me() and (tag == nil or mine == nil or tag == mine)
  end
  -- The name as this character reads and mails it: alone under its own tag, else "Name-Tag" (Bank:Alts' rule).
  function Bank.Addr(name, tag)
    if tag == nil or tag == "" or tag == Bank.Tag() then return name end
    return tostring(name) .. "-" .. tag
  end
  -- #1258: "Name-Tag" whoever reads it (what the setting stores); the name alone without a tag.
  function Bank.Full(name, tag)
    if not name or tag == nil or tag == "" then return name end
    return tostring(name) .. "-" .. tag
  end
  -- Does an entry's side (name, tag) mean the character (n, t)? A side saved without a tag matches by its name.
  function Bank.Is(name, tag, n, t) return name == n and (tag == nil or t == nil or t == "" or tag == t) end
  -- This character's address as a character under `tag` mails it.
  function Bank.MyAddrFor(tag)
    local mine = Bank.Tag()
    if tag == nil or mine == nil or tag == mine then return Bank.Me() end
    return Bank.Me() .. "-" .. mine
  end
  -- The name tags of the roster's characters called `name` in this world and faction, sorted.
  function Bank.TagsOf(name)
    local out = {}
    local ch = type(DingRushDB) == "table" and DingRushDB.chars
    local w, f = guidWorld(), myFaction()
    for key, r in pairs(type(ch) == "table" and ch or {}) do
      if type(r) == "table" and Bank.Norm(r.name or tostring(key):match("^(.-)%-") or key) == name
        and not (r.world and w and r.world ~= w) and not (r.faction and f and r.faction ~= f) then
        local t = r.tag or tostring(key):match("^[^-]*%-(.*)$") or ""
        if t ~= "" then out[#out + 1] = t end
      end
    end
    table.sort(out)
    return out
  end
  -- An entry's sender -> name, tag (its own, else the roster's only character of that name), the tags when several share it.
  function Bank.Asker(e)
    if e.fromTag then return e.from, e.fromTag end
    local tags = Bank.TagsOf(e.from)
    if #tags == 1 then return e.from, tags[1] end
    return e.from, nil, #tags > 1 and tags or nil
  end

  local db
  -- Entries under the old "<name tag>-<faction>" keys move to "<world>-<faction>", once a session; never overwrites, ledger lists join (#174).
  function Bank.Migrate(b)
    Bank.migrated = true
    b = type(b) == "table" and b or db()
    if not b then return end
    local list = {}
    local w, f = guidWorld(), myFaction()
    if w and f then list[#list + 1] = { myTag() .. "-" .. f, w .. "-" .. f } end
    local ch = type(DingRushDB) == "table" and DingRushDB.chars
    for _, c in pairs(type(ch) == "table" and ch or {}) do
      if type(c) == "table" and c.world and c.faction and c.tag and c.tag ~= "" then
        list[#list + 1] = { c.tag .. "-" .. c.faction, c.world .. "-" .. c.faction }
      end
    end
    local done = {}
    for _, kv in ipairs(list) do
      local old, new = kv[1], kv[2]
      if old ~= new and not done[old .. ">" .. new] then
        done[old .. ">" .. new] = true
        for _, name in ipairs({ "alts", "quiet", "picked" }) do
          local t = b[name]
          if t[old] ~= nil then
            if t[new] == nil then t[new] = t[old] end
            t[old] = nil
          end
        end
        if type(b.ledger[old]) == "table" then
          if type(b.ledger[new]) ~= "table" then b.ledger[new] = b.ledger[old]
          else for _, e in ipairs(b.ledger[old]) do b.ledger[new][#b.ledger[new] + 1] = e end end
          b.ledger[old] = nil
        end
      end
    end
  end

  function db()
    if type(DingRushDB) ~= "table" then return nil end
    local b = DingRushDB.bank
    if type(b) ~= "table" then b = {}; DingRushDB.bank = b end
    if type(b.alts) ~= "table" then b.alts = {} end
    if type(b.ledger) ~= "table" then b.ledger = {} end
    if type(b.quiet) ~= "table" then b.quiet = {} end
    if type(b.picked) ~= "table" then b.picked = {} end
    if not Bank.migrated then
      local ok, err = pcall(Bank.Migrate, b)
      if not ok then DR:Error("bank migrate", err) end
    end
    return b
  end
  Bank.DB = db

  -- The bank alt set in the settings for this world and faction, or nil.
  function Bank:Setting()
    local b = db()
    local v = b and b.alts[Bank.Key()]
    return type(v) == "string" and v ~= "" and v or nil
  end

  -- #174: the roster (DingRushDB.chars, account-wide) and the alts it gives
  -- This character writes itself into the roster: name, tag, world, faction, seen, city, rest, level and class
  -- (ProfPick.Remember's own four fields stay).
  function Bank:Remember(level)
    if type(DingRushDB) ~= "table" or not DR.CharKey then return end
    if type(DingRushDB.chars) ~= "table" then DingRushDB.chars = {} end
    local key = DR.CharKey()
    local c = DingRushDB.chars[key]
    if type(c) ~= "table" then c = {}; DingRushDB.chars[key] = c end
    c.name, c.tag = Bank.Me(), myTag()
    c.world, c.faction = guidWorld(), myFaction()
    c.seen = time and time() or 0
    local okM, map = pcall(function() return C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player") end)
    map = okM and tonumber(plainv(map)) or nil
    c.city = map and Live.CITY and Live.CITY[map] or nil
    local okR, rest = pcall(function() return IsResting and IsResting() end)
    c.rest = (okR and plainv(rest)) and true or nil
    c.level = tonumber(level) or myLevel()
    if not c.class and UnitClass then
      local okC, _, file = pcall(UnitClass, "player")
      file = okC and plainv(file) or nil
      if type(file) == "string" then c.class = file:upper() end
    end
    self.altsC = nil
  end

  local function remember(lvl) Bank:Remember(lvl) end
  DR:On("PLAYER_ENTERING_WORLD", function() C_Timer.After(5, DR.Safe("bank remember", function() remember() end)) end)
  DR:On("PLAYER_UPDATE_RESTING", DR.Safe("bank remember", function() remember() end))
  DR:On("ZONE_CHANGED_NEW_AREA", DR.Safe("bank remember", function() remember() end))
  DR:On("PLAYER_LEVEL_UP", DR.Safe("bank remember", function(_, lvl) remember(lvl) end))
  DR:On("PLAYER_LOGOUT", DR.Safe("bank remember", function() remember() end))

  -- "your level-11 warlock, in Stormwind"
  local function altDesc(e)
    local cls = type(e.class) == "string" and e.class:lower():gsub("_", " ") or nil
    local t = format("your %s%s", e.level and format("level-%d ", e.level) or "", cls or "character")
    if e.city then t = t .. ", in " .. e.city end
    return t
  end
  -- "Testalt: your level-11 warlock, in Stormwind"
  function Bank.AltLine(e)
    if type(e) ~= "table" then return "" end
    return format("%s: %s", tostring(e.to or e.name or "?"), altDesc(e))
  end

  -- an entry still out: not mailed back, posted, used up (listed) or, a buy errand (#248), done
  local function openEntry(e) return e.state ~= "back" and e.state ~= "listed" and e.state ~= "done" end
  Bank.OpenEntry = openEntry

  -- The characters of this world and faction that could be the bank alt, best first: {key, name, to, class, level, city, rest, seen, unsure, held, auto, why}.
  -- Ranked by: holds ledger items, parked in a city, confirmed over legacy rows, same name tag, last seen. auto: may be picked by itself
  -- (my level >= K.BANK_LEVEL and it is lower). Cached.
  function Bank:Alts()
    local now = GetTime and GetTime() or 0
    local c = self.altsC
    if c and now - c.t < K.CACHE_SEC then return c.list end
    local list = {}
    local ch = type(DingRushDB) == "table" and DingRushDB.chars
    if type(ch) == "table" then
      local me, myKey, w, f, tag = Bank.Me(), DR.CharKey and DR.CharKey() or "", guidWorld(), myFaction(), myTag()
      local lvl = myLevel()
      local need = DR.Setup and DR.Setup.K and DR.Setup.K.BANK_LEVEL or 8
      local heldT, heldN = {}, {} -- open entries by "Name-Tag", and by name for those saved without a tag (#1258)
      for _, e in ipairs(self:Ledger()) do
        if openEntry(e) and e.to and e.kind ~= "buy" then -- (#248: an errand holds nothing)
          local t, k = e.toTag and heldT or heldN, Bank.Full(e.to, e.toTag)
          t[k] = (t[k] or 0) + 1
        end
      end
      for key, r in pairs(ch) do
        if type(r) == "table" and key ~= myKey then
          local name = Bank.Norm(r.name or tostring(key):match("^(.-)%-") or key)
          local rtag = r.tag or tostring(key):match("^[^-]*%-(.*)$") or ""
          -- this character under an older key is not an alt; a namesake under another name tag is (#1258)
          local ok = name ~= nil and not (name == me and (rtag == "" or tag == "" or rtag == tag))
          if ok and r.world and w and r.world ~= w then ok = false end
          if ok and r.faction and f and r.faction ~= f then ok = false end
          if ok then
            local unsure = not (r.world and r.faction)
            local level = tonumber(r.level)
            local e = { key = key, name = name, tag = rtag, to = (rtag == "" or rtag == tag) and name or (name .. "-" .. rtag),
              class = r.class, level = level, city = r.city, rest = r.rest, seen = tonumber(r.seen or r.t) or 0,
              unsure = unsure or nil, held = (heldT[name .. "-" .. rtag] or 0) + (heldN[name] or 0),
              auto = (lvl >= need and level and level < lvl) and true or false }
            local why = {}
            if e.held > 0 then why[#why + 1] = "holds your items" end
            if r.city and r.rest then why[#why + 1] = "parked in " .. r.city end
            if unsure then why[#why + 1] = "not confirmed yet" end
            if rtag == tag then why[#why + 1] = "same name tag" end
            e.why = #why > 0 and table.concat(why, ", ") or "most recently seen"
            list[#list + 1] = e
          end
        end
      end
      table.sort(list, function(x, y)
        local xh, yh = x.held > 0, y.held > 0
        if xh ~= yh then return xh end
        local xp, yp = (x.city and x.rest) and true or false, (y.city and y.rest) and true or false
        if xp ~= yp then return xp end
        local xu, yu = x.unsure and true or false, y.unsure and true or false
        if xu ~= yu then return yu end
        local xt, yt = x.tag == tag, y.tag == tag
        if xt ~= yt then return xt end
        if x.seen ~= y.seen then return x.seen > y.seen end
        if x.name ~= y.name then return x.name < y.name end
        return tostring(x.key) < tostring(y.key)
      end)
    end
    self.altsC = { t = now, list = list }
    return list
  end

  -- The bank alt: the setting, else the profile's mail.to, else the best roster alt that may be picked by itself.
  -- Returns the name to mail ("Name-Tag" for another tag), "setting" | "profile" | "roster", and the roster entry.
  function Bank:Alt()
    local s = self:Setting()
    if s then
      -- #1258: the setting is "Name-Tag", or a name alone (set before the tags, or typed so): then this character first
      local sn, st = Bank.Split(s)
      if st == nil and sn == Bank.Me() then return sn, "setting" end
      for _, e in ipairs(self:Alts()) do if e.name == sn and (st == nil or e.tag == st) then return e.to, "setting", e end end
      return Bank.Addr(sn, st), "setting"
    end
    local r = Live.route
    local m = type(r) == "table" and r.mail
    local to = type(m) == "table" and Bank.Norm(m.to) or nil
    if to then return to, "profile" end
    for _, e in ipairs(self:Alts()) do
      if e.auto then return e.to, "roster", e end
    end
    return nil
  end

  local function changed()
    Live.mailSet, Bank.cand, Bank.altsC = nil, nil, nil
    if DR.Setup then DR.Setup.cache = nil end
    if DR.UI and DR.UI.Refresh then pcall(DR.UI.Refresh, DR.UI) end
  end
  Bank.Changed = changed

  -- Set (a name or "Name-Tag", #1258) or clear (nil, "", "none", "clear") the bank alt of this realm and faction. Returns what is stored.
  function Bank:SetAlt(name)
    local b = db()
    if not b then return nil end
    local w = trim(name):lower()
    local n, t
    if w ~= "" and w ~= "none" and w ~= "clear" and w ~= "off" then n, t = Bank.Split(name) end
    if n and t then -- a typed name tag as the account spells it
      local mine = Bank.Tag()
      if n == Bank.Me() and mine and mine:lower() == t:lower() then t = mine end
      for _, rt in ipairs(Bank.TagsOf(n)) do if rt:lower() == t:lower() then t = rt end end
    end
    n = Bank.Full(n, t)
    b.alts[Bank.Key()] = n
    b.picked[Bank.Key()] = nil
    changed()
    if DR.RecUI then DR:RecUI("settings", "bankAlt") end
    return n
  end

  -- Is the character you play the bank alt (by name and name tag)? With no setting, an open ledger entry to me also makes
  -- me the bank alt (a main mailed me from the roster pick).
  function Bank:IsBankAlt()
    local a = self:Setting()
    if a ~= nil then return Bank.IsMe(Bank.Split(a)) end
    for _, e in ipairs(self:Ledger()) do
      -- a routed letter doesn't make the receiver the bank alt (#115), nor does a buy errand (#248)
      if Bank.IsMe(e.to, e.toTag) and openEntry(e) and e.kind ~= "route" and e.kind ~= "buy" then return true end
    end
    return false
  end

  -- "Create a bank alt" is not suggested again (the setup row's menu); on nil only read.
  function Bank:Quiet(on)
    local b = db()
    if not b then return false end
    if on ~= nil then
      if on then b.quiet[Bank.Key()] = true else b.quiet[Bank.Key()] = nil end
      changed()
    end
    return b.quiet[Bank.Key()] == true
  end
  Bank._.K, Bank._.altDesc, Bank._.db, Bank._.itemCount, Bank._.money, Bank._.myLevel = K, altDesc, db, itemCount, money, myLevel
  Bank._.nameOf, Bank._.openEntry, Bank._.plainv, Bank._.trim = nameOf, openEntry, plainv, trim
end
