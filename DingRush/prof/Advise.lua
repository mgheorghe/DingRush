-- Craft advice part 3/3: Craft:Advise, the jobs, the row note and tooltip.
local _, DR = ...
local Craft = DR.Craft
local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local format, tonumber, tostring, type, pairs, ipairs, pcall = string.format, tonumber, tostring, type, pairs, ipairs, pcall
local tsort = table.sort
local K, DOT, TIMES, TOP, SEG_SHOW = Craft.K, Craft._.DOT, Craft._.TIMES, Craft._.TOP, Craft._.SEG_SHOW
local COLOR_HEX, itemName, num, money = Craft._.COLOR_HEX, Craft._.itemName, Craft._.num, Craft._.money
local PCallJ, crafts, recipeName, patternName = Craft._.PCallJ, Craft._.crafts, Craft._.recipeName, Craft._.patternName
local sideOf, segText = Craft._.sideOf, Craft._.segText

local adviseRank, aheadKey -- set and used only in this part
-- The session review (#43) records the row's advice: an ad when it appears or changes.
local function shown(p, adv)
  if type(adv) == "table" and adv.text and adv.kind ~= "noscan" and DR.Advice then
    DR:Advice("craft", "craft:" .. tostring(p.name), adv.text, adv.recipe and { recipe = adv.recipe } or nil)
  end
  return adv
end

-- #83: where the next rank's book or quest is, in the hover
function adviseRank(adv, p, myLevel)
  if type(adv) == "table" and not adv.bookNote then
    local okR, rs = pcall(function() return Craft.RankSource(p.name, p.max) end)
    if okR and rs and #rs.list > 0 then
      local okH, pick, near = pcall(Craft.RankPick, rs, myLevel)
      if okH then adv.rank, adv.bookNote = rs, Craft.RankHover(rs, pick, near) end
    end
  end
end

-- #108: a job's key part for an `ahead` (nil, false, or the trainer stop's fields)
function aheadKey(a)
  if type(a) ~= "table" then return tostring(a) end
  local ks = {}
  for k, v in pairs(a) do ks[#ks + 1] = tostring(k) .. "=" .. tostring(v) end
  table.sort(ks)
  return "{" .. table.concat(ks, ",") .. "}"
end

-- DR.Craft:Advise(p, side, ahead, myLevel, quiet): the advice table (the row, the hover, tests, /dr prof). p = {name, rank,
-- max}, side = route.side, ahead = Nav:TrainerStops()[name] (false: no stop, nil: no route). One memo per profession
-- (Craft.cache[name], #183) while the inputs stay and you stand within MEMO.MOVE_YD, at most MEMO.SEC; a re-entry logs an error.

-- True when an advice build is open on this call's stack (its job's, or one made where it was asked) (#171)
function Craft.AdviseOpen()
  local J = Craft.JOBS
  if J.Inside() and tostring(J.cur.key):sub(1, 7) == "advise " then return true end
  for _, c in pairs(Craft.cache or {}) do
    if Craft.Memo.Busy(c) == "nested" then return true end
  end
  return false
end

local ADVISE_NAMES = Craft.Memo.Names({ "name", "rank", "max", "your level", "goal", "recipe book", "bag",
  "quest" }, { "equip", "zone", "level" })
ADVISE_NAMES[#ADVISE_NAMES + 1] = "bank and mail"
function Craft:Advise(p, side, ahead, myLevel, quiet) -- quiet (#20): no ad for the session review
  if type(p) ~= "table" then return nil end
  self.cache = self.cache or {}
  local s = sideOf(p, side)
  -- #1011: this profession's own rank, max and recipe book, not DR.Gen.skills (another profession's skill-up)
  local key = format("%s:%s:%s:%s:%s:%d:", tostring(p.name), tostring(p.rank), tostring(p.max), tostring(myLevel),
    tostring(s and s.goal), Craft.BookMark(p.name)) .. Craft.BagKey(p.name) .. ":" .. Craft.QuestMark() .. ":"
    .. Craft.Memo.Key("equip", "zone", "level") .. ":" .. tostring(Craft.holdVer or 0) -- #109: the bank and mail the rows count
  local name = tostring(p.name)
  local c = self.cache[name]
  local J = Craft.JOBS
  local jb = self.jobBuild and self.jobBuild[name]
  if jb and J.Inside() then -- (#108: the job's own build, asked again from inside it)
    Craft.Memo.Reentry("Craft:Advise " .. name, jb)
    return jb.adv
  end
  local busy = Craft.Memo.Busy(c)
  if busy == "nested" then
    Craft.Memo.Reentry("Craft:Advise " .. name, c)
    return c.adv
  elseif busy == "suspended" then -- #133: its job yielded mid-build: the last advice, what is built on it made again
    Craft.Memo.Served()
    local a = c.alt -- (#143: the caller's own ahead's, as the job path serves it)
    local last = (type(a) == "table" and Craft.Memo.Same(a.ahead, ahead) and a.adv) or c.adv
    return quiet and last or shown(p, last)
  elseif busy == "stale" then
    c.building, c.co, c.job = nil, nil, nil
  end
  if type(c) == "table" and Craft.Memo.Hit(c, key, true) and Craft.Memo.Same(c.ahead, ahead) then
    return quiet and c.adv or shown(p, c.adv)
  end
    -- #111: two callers ask with two `ahead`s (the window's false, the keep index's nil with no trainer stop): the
    -- other one's memo waits beside (c.alt) and comes back to the front when asked for, so the two don't make each
    -- other's advice again every time (Craft:Compute 8 times in a quiet minute)
  local alt = type(c) == "table" and c.alt or nil
  if type(alt) == "table" and Craft.Memo.Same(alt.ahead, ahead) and Craft.Memo.Hit(alt, key, true) then
    alt.alt, c.alt = c, nil
    self.cache[name] = alt
    return quiet and alt.adv or shown(p, alt.adv)
  end
    -- #108: in the game the last advice now (the same ahead's when there is one), the new one in a job
  if J.On() and not J.Inside() then
    local pc = {}
    for k, v in pairs(p) do pc[k] = v end
    local last = (type(alt) == "table" and Craft.Memo.Same(alt.ahead, ahead) and alt) or c
    local why
    if J.Counting() then -- #1023: what moved
      why = "advise: " .. ((type(last) == "table" and not Craft.Memo.Same(last.ahead, ahead)) and "ahead"
        or Craft.Memo.Why(last, key, true, ADVISE_NAMES))
    end
    J.Add("advise " .. name .. "|" .. aheadKey(ahead), Craft.AdviseJob,
      { self, pc, side, Craft.Memo.Copy(ahead), myLevel, key, n = 6 }, Craft.AdviseJobFailed, true, why)
    Craft.Memo.Served()
    local adv = type(last) == "table" and last.adv or nil
    return quiet and adv or shown(p, adv)
  end
  local m = { adv = c and c.adv, building = true, t0 = GetTime and GetTime() or 0 }
  do local co, main = coroutine.running(); m.co = (co and not main) and co or nil end -- (#133: nil = the main thread)
  if J.Inside() then m.job = J.cur end -- (#143: stale only once this job is gone)
  if type(c) == "table" then
    if Craft.Memo.Same(c.ahead, ahead) then m.alt = alt else m.alt, c.alt = c, nil end
  end
  self.cache[name] = m
  local snap = Craft.Memo.Begin()
  local ok, adv = PCallJ(self.Compute, self, p, side, ahead, myLevel)
  if not ok then DR:Error("craft advise", adv); adv = nil end
  adviseRank(adv, p, myLevel)
  m.building, m.said, m.co, m.job = nil, nil, nil, nil
  m.adv, m.ahead = adv, Craft.Memo.Copy(ahead)
  Craft.Memo.Set(m, key, true, "advise", snap)
  if self.cache[name] ~= m then self.cache[name] = m end -- (a Craft.cache = {} during the build: kept anyway)
  if quiet then return adv end
  return shown(p, adv)
end

-- #108: a job that raised: no advice, as a build that raised gives (kept until its counters move)
function Craft.AdviseJobFailed(_, self, p, side, ahead, myLevel, key)
  local name = tostring(p.name)
  if self.jobBuild then self.jobBuild[name] = nil end
  local m = Craft.Memo.Set({ ahead = ahead }, key, true, "advise")
  self.cache = self.cache or {}
  local c = self.cache[name]
  if type(c) == "table" and c.building then return end
  if type(c) == "table" then
    if Craft.Memo.Same(c.ahead, ahead) then m.alt = c.alt else m.alt, c.alt = c, nil end
  end
  self.cache[name] = m
end

-- #108: the advice made in a job (Craft.JOBS): Craft:Compute in slices (no pcall: it pauses), then its memo goes
-- in front of the profession's (the one it replaces beside it when its ahead differs, as Craft:Advise keeps them).
-- Its value is never cut: it was made on what was there when it ran.
function Craft.AdviseJob(self, p, side, ahead, myLevel, key)
  local name = tostring(p.name)
  local c0 = self.cache and self.cache[name]
  -- #1011: made meanwhile (the keep index's job asks the same advice): no second build
  if type(c0) == "table" and not c0.building and c0.k == key and Craft.Memo.Same(c0.ahead, ahead) then return c0.adv end
  Craft.JobWalk()
  self.jobBuild = self.jobBuild or {}
  local m = { adv = c0 and c0.adv }
  self.jobBuild[name] = m
  local adv = self:Compute(p, side, ahead, myLevel)
  self.jobBuild[name] = nil
  adviseRank(adv, p, myLevel)
  m.adv, m.ahead = adv, ahead
  Craft.Memo.Set(m, key, true, "advise")
  self.cache = self.cache or {}
  local c = self.cache[name]
  if type(c) == "table" and not c.building then
    if Craft.Memo.Same(c.ahead, ahead) then m.alt = c.alt else m.alt, c.alt = c, nil end
  end
  if not (type(c) == "table" and c.building) then self.cache[name] = m end
  return adv
end

-- #20 (Value.Point): m(sigma), the net material copper a point at skill k of the cheapest plannable recipe, as
-- plan() priced the segment holding k in prof's last advice (Craft.cache, or adv): the segment's cost less the craft
-- time (effort a craft) over its points. nil without an advice or a segment at k (Value.lua then takes its prior).
function Craft.MatPerPoint(prof, k, adv)
  if adv == nil then
    local c = type(Craft.cache) == "table" and Craft.cache[prof] or nil
    adv = type(c) == "table" and c.adv or nil
  end
  local segs = type(adv) == "table" and adv.segments or nil
  if type(segs) ~= "table" or not num(k) then return nil end
  for _, st in ipairs(segs) do
    if type(st) == "table" and type(st.c) == "table" and num(st.from) and num(st.to) and num(st.cost)
      and st.from <= k and k < st.to then
      return (st.cost - (st.c.effort or K.EFFORT) * (num(st.expected) or 0)) / (st.to - st.from)
    end
  end
  return nil
end

-- #109: the kinds whose row is Craft.Row (the gathering and rank-book rows keep their own text)
Craft.ROW_KIND = { craft = true, mats = true, train = true, pattern = true, gear = true, gate = true }
-- DR.Craft:Note(p, side, ahead, myLevel, fallback): the row's text (UI.ProfNote), nil to keep the fallback. Without a
-- scan: "open X to plan", then the fallback (so on a wrapped row the trainer part lands on line 2).
function Craft:Note(p, side, ahead, myLevel, fallback)
  local adv = self:Advise(p, side, ahead, myLevel)
  if not adv or adv.kind == "idle" or not adv.text then return nil end -- #109: idle: nothing to do here
  if adv.kind == "noscan" then
    if fallback and fallback ~= "" then return adv.text .. DOT .. fallback end
    return adv.text
  end
  if (Craft.ROW_KIND[adv.kind] or adv.kind == "gather") and DR.CraftLineHeld
    and DR.CraftLineHeld("craft:" .. tostring(p.name), adv.text) then return nil end -- #1400, #1432
  if Craft.ROW_KIND[adv.kind] then -- #109: the head, the why, the step (what fits the tile's two lines)
    return Craft.Row(adv, Craft.MATS and Craft.MATS.ROW_CHARS) or adv.text
  end
  return adv.text
end

-- DR.Craft:Tooltip(tt, p, side, ahead, myLevel): adds the hover lines to a shown tooltip: the why, top options, the
-- shopping list, pattern sources, the plan, the price source.
function Craft:Tooltip(tt, p, side, ahead, myLevel)
  if not (tt and tt.AddLine) then return end
  local T = DR.Tip -- #82
  local adv = self:Advise(p, side, ahead, myLevel)
  if not adv then return end
  if adv.why then -- #109: the why first, then the steps and the money
    T.Note(tt, "Why: " .. adv.why .. (adv.stepText and (DOT .. adv.stepText) or ""), { 0.9, 0.9, 0.6 })
    local lines = {}
    for _, st in ipairs(adv.steps or {}) do
      local t = Craft.StepText(st)
      if t and #lines < 6 then lines[#lines + 1] = t end
    end
    if #lines > 0 then
      T.Gap(tt)
      T.Head(tt, "Materials")
      for _, t in ipairs(lines) do T.Note(tt, t) end
    end
    for i, sl in ipairs(adv.sell or {}) do
      if i > 3 then break end
      T.Note(tt, "To sell: " .. Craft.SellText(sl), { 0.6, 0.9, 0.6 })
    end
  end
  if adv.gear and DR.Gear then pcall(DR.Gear.CraftTooltip, DR.Gear, tt, adv.gear) end -- #44
  local gg = adv.gear
  if type(gg) == "table" and gg.ready and gg.known and adv.kind ~= "gear" then
    -- #72: the gear craft is a side job, not the skill-up pick
    local pct
    for _, o in ipairs(adv.options or {}) do if o.c.gear then pct = floor(o.chance * 100 + 0.5) end end
    T.Gap(tt)
    T.Item(tt, "Gear", format("craft one %s any time (%s)%s", tostring(gg.name),
      gg.empty and format("%s is empty", tostring(gg.slot)) or format("for your %s", tostring(gg.slot)),
      pct and format(", %d%% skill-up now", pct) or ""), { 0.6, 0.9, 0.6 })
  end
  -- #160: the quests that want this profession's items: on the plan (its craft steps) or left off it (a side task)
  local qc = Craft.QuestCrafts(p.name)
  if #qc > 0 then
    T.Gap(tt)
    T.Head(tt, "Quest items to make")
    for _, e in ipairs(qc) do T.Item(tt, e.label, e.text, e.side and T.GREY or { 0.6, 0.9, 0.6 }) end
  end
  if adv.trainNote then T.Note(tt, adv.trainNote, { 0.6, 0.9, 1 }) end
  if adv.foldNote then T.Note(tt, adv.foldNote, { 0.6, 0.9, 1 }) end -- #148: the stop a pattern pickup is folded into
  if adv.unconfirmed then T.Note(tt, adv.unconfirmed, { 1, 0.75, 0.4 }) end -- #101
  if adv.bookNote then T.Note(tt, adv.bookNote, { 0.6, 0.9, 1 }) end -- #83
  if adv.kind == "book" or adv.kind == "quest" then return end
  if adv.kind == "noscan" then
    T.Note(tt, format("Open %s once: DingRush reads its recipes to pick the cheapest skill-ups.", p.name))
    return
  end
  if adv.kind == "gather" then
    if adv.fish and DR.Fishing then pcall(DR.Fishing.Tooltip, DR.Fishing, tt) end -- #46
    -- #55: the count to the milestone and every node type on the map with its band
    if adv.countText then T.Note(tt, adv.countText) end
    local L = DR.Live
    local info = adv.bands
    if not info and p.name == "Skinning" and L and L.SkinInfo then
      local okS, si = pcall(L.SkinInfo, L, p.rank, p.max)
      info = okS and type(si) == "table" and si or nil
    end
    if info and L and L.GatherTooltip then
      pcall(L.GatherTooltip, tt, info, p.name == "Skinning" and format("Beasts around you at Skinning %d:", p.rank)
        or format("%s %d, node types on this map:", p.name, p.rank))
    end
        -- #90: where on this map, your quest path, a loop (the last result: never made in a tooltip)
    local Gt = DR.Gather
    local wr = Gt and ((Gt.Last and Gt.Last(p.name, (DR.Pos()))) or adv.where)
    if wr and Gt.Tooltip then pcall(Gt.Tooltip, tt, wr) end
    return
  end
  local opts = adv.options or {}
  if #opts > 1 then -- shown in the order of the number printed (the plan's own ranking has more terms) (#197)
    local c = {}
    for i, o in ipairs(opts) do c[i] = o end
    opts = c
    tsort(opts, function(a, b)
      local x, y = a.perPoint or 0, b.perPoint or 0
      if x ~= y then return x < y end
      if a.score ~= b.score then return a.score < b.score end
      return (a.c.id or 0) < (b.c.id or 0)
    end)
  end
  if #opts > 0 then
    T.Gap(tt)
    T.Head(tt, format("Cheapest per skill point at %d", p.rank))
    if adv.reason then T.Note(tt, adv.reason, { 0.9, 0.9, 0.6 }) end -- #100
    for i = 1, min(TOP, #opts) do
      local o = opts[i]
      local per = o.perPoint
      local txt = per < 0 and (money(-per) .. " profit/pt") or (money(per) .. "/pt")
      local tag = o.c.learned and "" or (o.c.entry and o.c.entry.source == "trainer" and " (train)" or " (pattern)")
      if adv.naowh and adv.naowh.id == o.c.id then tag = tag .. " (Naowh)" end -- #72: its plan's pick
      T.Item(tt, format("|cff%s%s|r%s", COLOR_HEX[o.colour] or "ffffff", recipeName(o.c), tag),
        format("%s, %d%% (%s)", txt, floor(o.chance * 100 + 0.5), o.colour))
    end
    -- #77: a product that is an XP buff (Boiled Clams) is eaten, not sold: keep enough for its uptime
    local XB = DR.XPBuff
    for i = 1, (XB and min(TOP, #opts) or 0) do
      local pid = opts[i].c and tonumber(opts[i].c.product)
      local okW, why = pcall(function() return pid and XB:KeepWhy(pid) end)
      if okW and why then
        T.Note(tt, format("%s: %s; sell only the rest", itemName(pid) or "it", why), { 0.5, 1, 0.5 })
        break
      end
    end
  end
  if adv.shop and #adv.shop > 0 then
    T.Gap(tt)
    T.Head(tt, format("Shopping list for %s%d", TIMES, adv.count or 0))
    local total = 0
    for _, s in ipairs(adv.shop) do
      total = total + s.each * s.count
      T.Item(tt, format("%s %s%d%s", itemName(s.item) or ("item " .. s.item), TIMES, s.count,
        s.have and format(" (have %d)", s.have) or ""), format("%s each, %s", money(s.each), s.from))
    end
    T.Row(tt, "Total", money(total))
  elseif adv.kind == "craft" then
    T.Gap(tt)
    T.Row(tt, "Materials", "all in your bags or bank", { 0.6, 0.9, 0.6 })
  end
  local pats = {}
  for _, r in ipairs(adv.learn or {}) do pats[#pats + 1] = r end
  for _, r in ipairs(adv.patterns or {}) do pats[#pats + 1] = r end
  if #pats > 0 then
    T.Gap(tt)
    T.Head(tt, "Recipes to learn")
    for i, r in ipairs(pats) do
      if i > 4 then break end
      local src = Craft.Sources(r)
      T.Item(tt, format("%s (%d)", r.entry and r.entry.recipe and patternName(r, p.name) or recipeName(r), r.skill or 0),
        #src > 0 and table.concat(src, ", ") or "source unknown")
    end
  end
  -- #72: the segments after the row's, to the cap, and Naowh's plan against ours
  local segs = adv.segments or {}
  if #segs > 0 then
    local lines, total, last = {}, 0, nil
    local rowTo = adv.to
    for i, st in ipairs(segs) do
      if st.from < p.max then -- the rest needs the next rank first
        total, last = total + (st.cost or 0), st
        local row = i == 1 and (adv.recipe == st.c.id or (adv.gear and st.c.gear))
        if row and rowTo and rowTo < st.to and st.c.learned then
          -- the row stops at the milestone (the next rank): the same recipe goes on after it
          local m = max(1, ceil(crafts(st.c, rowTo, st.to)))
          lines[#lines + 1] = format("%s %s%d more to %d", recipeName(st.c), TIMES, m, st.to)
        elseif not (row and (not rowTo or rowTo >= st.to)) and #lines < SEG_SHOW then
          lines[#lines + 1] = segText(st, p.name, p.rank)
        end
      end
    end
    last = last or segs[1]
    local worth = total > 0 and (DOT .. "~" .. money(total)) or total < 0 and (DOT .. "~" .. money(-total) .. " profit") or ""
    local head = format("Skill-up plan to %d%s", min(last.to, p.max), worth)
    if #lines > 0 then
      T.Gap(tt)
      T.Head(tt, head)
      for i, l in ipairs(lines) do T.Item(tt, i == 1 and "Next" or "Then", l) end
    end
    if last.to < min(adv.planTo or last.to, p.max) then
      T.Note(tt, format("No known recipe gives skill from %d: new recipes at the trainer", last.to), T.GREY)
    end
  end
  if adv.naowh and adv.naowh.text then T.Gap(tt); T.Note(tt, adv.naowh.text, { 0.6, 0.75, 0.95 }) end
  local est = adv.cost and adv.cost.est
  T.Gap(tt)
  T.Item(tt, "Prices", format("%s%s", adv.source or "vendor only", est and " (some estimated from vendor sell value)" or ""), T.GREY)
end
