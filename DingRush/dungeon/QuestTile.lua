-- Dungeon quests tile (#524): inside a dungeon, with one picked or its step NOW, the NEXT card shows the dungeon's
-- quests as whole chains (town steps too), each step done / active / ready / pickup / later / blocked, with counts.
-- D.QuestChains(key) is the model, D.QuestTileRows(m) its rows, D.QuestTileApply(rows, Nav, n) puts them on the card.
local _, DR = ...
local D = DR.Dungeon
local format, tonumber, tostring, type, ipairs, pcall = string.format, tonumber, tostring, type, ipairs, pcall
local tsort = table.sort
local pairs = pairs
local myLevel, questDone, questInLog = D._.myLevel, D._.questDone, D._.questInLog

local K = { ROWS = 8, DEPTH = 12, WIDTH = 56 }
D.QUEST_TILE = K
local EMPTY = {}
local TICK = "|TInterface\\Buttons\\UI-CheckBox-Check:12:12|t"
-- the step colours: done grey, active bright blue, ready green, pickup gold, later violet, blocked dim
local COLOR = { done = "808080", active = "40d0ff", ready = "40ff40", pickup = "ffd040", before = "ffb040", later = "c090ff", blocked = "606060",
  other = "c0c0c0" } -- other: another class's list (#767), no state of yours
local MARK = { done = TICK, active = ">", ready = "?", pickup = "!", before = "!", later = "-", blocked = "x", other = "-" }
local RANK = { ready = 1, active = 2, pickup = 3, before = 4, later = 5, blocked = 6, done = 7, other = 8 }
D.QUEST_TILE_COLOR = COLOR

local function qget(q, field)
  local Q = DR.Data.Quests()
  if not (type(Q) == "table" and type(Q.Get) == "function") then return nil end
  local ok, v = pcall(Q.Get, q, field)
  return ok and v or nil
end

-- the prerequisites to walk back from: one of preQuestSingle (done > in log > yours > first) and all of preQuestGroup
local function prereqs(f)
  local out = {}
  if #f.pre1 > 0 then
    local pick
    for _, x in ipairs(f.pre1) do if questDone(x) then pick = x break end end
    for _, x in ipairs(f.pre1) do if not pick and questInLog(x) then pick = x end end
    for _, x in ipairs(f.pre1) do
      local fx = not pick and D.QuestFacts(x)
      if fx and fx.mine then pick = x end
    end
    out[1] = tonumber(pick or f.pre1[1])
  end
  for _, x in ipairs(f.preG) do out[#out + 1] = tonumber(x) end
  return out
end

-- a step's state and its reason; before = the step before it in the chain (its name for "after X"), open = not done
local function stepState(q, f, before, open)
  if questDone(q) then return "done" end
  if questInLog(q) then
    local N = DR.Nav
    return (N and N.ObjectivesDone and N.ObjectivesDone(q)) and "ready" or "active"
  end
  if f and not f.mine then return "blocked", "not for your race or class" end
  if f and f.req and f.req > myLevel() then return "blocked", format("from level %d", f.req) end
  local pre = f and prereqs(f) or EMPTY
  if open and #pre == 0 then return "later", "after " .. before end -- linked by nextQuestInChain only
  for _, x in ipairs(pre) do
    if not questDone(x) then return "later", before and ("after " .. before) or "after its prerequisite" end
  end
  return "pickup"
end

-- the chains' graph: every dungeon quest, its prerequisites back to the first and its nextQuestInChain onwards
local function graph(dq)
  local nodes, order, edges = {}, {}, {}
  local function add(q, depth)
    q = tonumber(q)
    if q and nodes[q] then return q end
    if not q or depth > K.DEPTH then return nil end -- past the cap: no node, so no edge to it (#865)
    local f = D.QuestFacts(q)
    nodes[q] = { q = q, f = f }
    order[#order + 1] = q
    for _, x in ipairs(f and prereqs(f) or EMPTY) do
      if add(x, depth + 1) then edges[#edges + 1] = { x, q, pre = true } end
    end
    local nx = tonumber(qget(q, "nextQuestInChain"))
    local isPre = false -- (#1316: its prerequisite named as its next quest too: the prerequisite counts)
    for _, x in ipairs(f and prereqs(f) or EMPTY) do isPre = isPre or x == nx end
    if nx and nx > 0 and nx ~= q and not isPre and add(nx, depth + 1) then edges[#edges + 1] = { q, nx } end -- (0: none)
    return q
  end
  for _, q in ipairs(dq) do add(q, 0) end
  return nodes, order, edges
end

-- the chains: connected parts of the graph, each in prerequisite order (ties: level, then id)
local function chainsOf(nodes, order, edges)
  local up = {}
  local function find(q) while up[q] and up[q] ~= q do q = up[q] end return q end
  for _, q in ipairs(order) do up[q] = q end
  for _, e in ipairs(edges) do local a, b = find(e[1]), find(e[2]); if a ~= b then up[b] = a end end
  local indeg, outs = {}, {}
  for _, q in ipairs(order) do indeg[q], outs[q] = 0, {} end
  for _, e in ipairs(edges) do indeg[e[2]] = indeg[e[2]] + 1; outs[e[1]][#outs[e[1]] + 1] = e[2] end
  local function lv(q) local f = nodes[q].f return (f and f.level) or 0 end
  local function less(a, b) if lv(a) ~= lv(b) then return lv(a) < lv(b) end return a < b end
  local groups, gorder = {}, {}
  for _, q in ipairs(order) do
    local r = find(q)
    if not groups[r] then groups[r] = {}; gorder[#gorder + 1] = r end
    groups[r][#groups[r] + 1] = q
  end
  local out = {}
  for _, r in ipairs(gorder) do
    local ready, seq, left = {}, {}, {}
    for _, q in ipairs(groups[r]) do left[q] = true; if indeg[q] == 0 then ready[#ready + 1] = q end end
    while #seq < #groups[r] do
      if #ready == 0 then -- #1316: quests in a ring: one with no prerequisite left goes first, then the lowest; none is lost
        local waits, best = {}, nil
        for _, e in ipairs(edges) do if e.pre and left[e[1]] then waits[e[2]] = true end end
        for _, q in ipairs(groups[r]) do
          local w, b = waits[q], best and waits[best]
          if left[q] and (not best or (b and not w) or (not w == not b and less(q, best))) then best = q end
        end
        ready[1] = best
      end
      tsort(ready, less)
      local q = table.remove(ready, 1)
      seq[#seq + 1], left[q] = q, nil
      for _, x in ipairs(outs[q]) do indeg[x] = indeg[x] - 1; if indeg[x] == 0 and left[x] then ready[#ready + 1] = x end end
    end
    out[#out + 1] = seq
  end
  return out
end

-- #780 step 7: the chains of the world's derived chain table (chainOf(q) = {chain_id, step}), each in step order; a
-- quest in none is a chain of its own
local function chainsFrom(order, chainOf)
  local groups, gorder, step = {}, {}, {}
  for _, q in ipairs(order) do
    local c = chainOf(q)
    local id = type(c) == "table" and tonumber(c[1]) or -q
    step[q] = type(c) == "table" and tonumber(c[2]) or 0
    if not groups[id] then groups[id] = {}; gorder[#gorder + 1] = id end
    groups[id][#groups[id] + 1] = q
  end
  local out = {}
  for _, id in ipairs(gorder) do
    local g = groups[id]
    tsort(g, function(a, b) if step[a] ~= step[b] then return step[a] < step[b] end return a < b end)
    out[#out + 1] = g
  end
  return out
end
-- chainOf for chainsFrom: DingRush_Quests' `chain`, nil when it is not loaded whole (the public build's is partial)
function D.WorldChains()
  local deps = DR.Data and DR.Data.world and DR.Data.world.questdeps
  if type(deps) ~= "table" or deps.partial then return nil end
  return function(q) local d = deps[q] return type(d) == "table" and d.chain or nil end
end

-- {key, name, total, done, inlog, ready, chains = {{steps = {{q, name, level, state, why, obj, who, at, reward}}, state,
-- done, first}}} or nil without the dungeon. No quests: chains is empty. One step per quest, ordered best state first.
function D.QuestChains(key)
  local e = key and D.Entry(key)
  if type(e) ~= "table" then return nil end
  local okC, card = pcall(D.QuestCard, e)
  if not okC then DR:Error("dungeon quest chains", card); card = nil end
  local dq, rw = {}, {}
  for _, it in ipairs(type(card) == "table" and card.list or EMPTY) do
    dq[#dq + 1] = it.q
    local p = type(it.rewards) == "table" and it.rewards.pick
    if p and p.suits then rw[it.q] = p.name end
  end
  return D.ChainModel(e.key, tostring(e.name or key), dq, rw, { dungeon = true })
end

-- #767: the model of any quest list (class mode too); opts.other: no state of yours, opts.byLevel: chains by level,
-- opts.chain (#780): chains from the world's chain table (D.WorldChains) instead of the graph's connected parts
function D.ChainModel(key, name, dq, rw, opts)
  opts = opts or EMPTY
  local m = { key = key, name = name, total = 0, done = 0, inlog = 0, ready = 0, chains = {} }
  if #dq == 0 then return m end
  local nodes, order, edges = graph(dq)
  local N = DR.Nav
  local inDq = {}
  for _, q in ipairs(dq) do inDq[tonumber(q) or q] = true end
  for _, seq in ipairs(opts.chain and chainsFrom(order, opts.chain) or chainsOf(nodes, order, edges)) do
    local c = { steps = {}, state = "done", done = 0 }
    local before, open, gate, run
    for _, q in ipairs(seq) do
      local f = nodes[q].f
      local name = (f and f.name) or (N and N.QuestName and N.QuestName(q)) or ("quest " .. q)
      local st, why
      if opts.other then st = "other" else st, why = stepState(q, f, before, open) end
      -- #787: in a dungeon, a step whose chain is open to you now is done before you go in; "later" only behind a gate
      if opts.dungeon and st == "later" then
        if gate then why = tostring(why) .. ": " .. gate
        elseif run then why = "after this run: " .. run .. " is done inside"
        else st, why = "before", "before you go in: " .. tostring(why) end
      end
      if st == "blocked" then gate = gate or why end
      -- #787: an open step done inside (a two-entry chain): what follows it waits for a later run
      if opts.dungeon and inDq[q] and (st == "pickup" or st == "before" or st == "active") then run = run or name end
      local s = { q = q, name = name, level = f and f.level, req = f and f.req, state = st, why = why,
        reward = st ~= "done" and rw[q] or nil }
      if st == "active" then s.obj = D.QuestObjective(q)
      elseif st == "ready" then s.who, s.at = f and f.taker, f and f.takerAt
      elseif st ~= "done" then s.who, s.at = f and f.giver, f and f.giverAt end
      local G = not opts.other and DR.Goto -- #747: a summon item its objective needs and you don't have
      local need = (st == "active" or st == "pickup") and G and G.Need and G.Need(q)
      if need and not need.have then s.need = need end
      c.steps[#c.steps + 1] = s
      if RANK[st] < RANK[c.state] then c.state = st end
      if st == "done" then c.done = c.done + 1; m.done = m.done + 1 end
      if st == "active" or st == "ready" then m.inlog = m.inlog + 1 end
      if st == "ready" then m.ready = m.ready + 1 end
      m.total = m.total + 1
      before, open = name, st ~= "done"
      if opts.dungeon and st == "pickup" and not (f and f.giverAt and f.giverAt == m.name) then s.before = true end
    end
    c.first = c.steps[1] and (c.steps[1].level or 0) or 0
    m.chains[#m.chains + 1] = c
  end
  tsort(m.chains, function(a, b)
    if not opts.byLevel and RANK[a.state] ~= RANK[b.state] then return RANK[a.state] < RANK[b.state] end
    if a.first ~= b.first then return a.first < b.first end
    return a.steps[1].q < b.steps[1].q
  end)
  return m
end

-- a step's text: the mark, [level] name and its detail (progress, where to hand in, who gives it, after X, why not)
local function place(s)
  if s.who and s.at then return tostring(s.who) .. ", " .. tostring(s.at) end
  return s.who or s.at
end
local function detail(s)
  if s.need then return "needs the " .. tostring(s.need.name) end
  if s.state == "active" then return s.obj or "in your log"
  elseif s.state == "ready" then local p = place(s) return "hand in" .. (p and (": " .. p) or "")
  elseif s.state == "pickup" then
    local p = place(s)
    return (s.before and "before you go in: " or "") .. (p and ("from " .. p) or "pick up")
  elseif s.state == "later" or s.state == "blocked" or s.state == "before" then return s.why
  elseif s.state == "other" then local p = place(s) return p and ("from " .. p) or nil end
  return nil
end
function D.QuestStepText(s, indent)
  local lv = s.level and format("[%d] ", s.level) or ""
  local d = detail(s)
  local body = lv .. tostring(s.name)
  local mark = MARK[s.state] or ""
  local head = (indent and "  " or "") .. (s.state == "done" and mark or ("|cff" .. COLOR[s.state] .. mark .. "|r"))
  local short = head .. " |cff" .. COLOR[s.state] .. body .. "|r"
  if not d then return short, { short } end
  return short .. "  |cff" .. (s.state == "done" and COLOR.done or "c0c0c0") .. tostring(d) .. "|r", { short }
end

-- the hover of a chain: every step with its state
local function chainTip(c)
  local t = { { title = format("Chain: %d / %d done", c.done, #c.steps) } }
  for _, s in ipairs(c.steps) do
    local d = detail(s)
    t[#t + 1] = format("|cff%s%s%s|r%s", COLOR[s.state], s.level and format("[%d] ", s.level) or "", tostring(s.name),
      d and ("  " .. d) or (s.state == "done" and "  done" or ""))
    if s.reward then t[#t + 1] = "    reward for you: " .. tostring(s.reward) end
    for _, l in ipairs(s.need and DR.Goto.NeedLines(s.need) or EMPTY) do t[#t + 1] = "    " .. l end
  end
  return t
end

-- the rows: {{text, short, tip, q, strike}}, at most K.ROWS. A done chain is one struck line. Past the budget: the open
-- chains' done steps go (their hover keeps them) and the done chains share one line; then an open chain is its first
-- open step with "+N after"; then the last row says how many more. Every row's hover lists its whole chain.
local function build(m, level, chains, wing)
  local rows, doneChains = {}, {}
  for _, c in ipairs(chains) do
    local tip = chainTip(c)
    if c.state == "done" then
      local last = c.steps[#c.steps]
      local name = #c.steps > 1 and (c.steps[1].name .. " -> " .. last.name) or last.name
      doneChains[#doneChains + 1] = { text = format("%s |cff808080%s (%d/%d)|r", TICK, name, c.done, #c.steps), tip = tip,
        q = last.q, strike = true, name = last.name }
    else
      local k, n = 1, #c.steps
      if level >= 1 then while k < n and c.steps[k].state == "done" do k = k + 1 end end
      local stop = n
      if level >= 2 then stop = k end
      for i = k, stop do
        local s = c.steps[i]
        local text, short = D.QuestStepText(s, i > k)
        if i == stop and stop < n then text = text .. format("  |cff808080+%d after|r", n - stop) end
        local w = wing and wing(s.q)
        if w then text = text .. "  |cffc090ff" .. w .. "|r"; short = { short[1] .. " (" .. w .. ")" } end
        rows[#rows + 1] = { text = text, short = short, tip = tip, q = s.q, strike = s.state == "done" }
      end
    end
  end
  if level >= 1 and #doneChains > 1 then
    local tip = { { title = "Done chains" } }
    for _, r in ipairs(doneChains) do tip[#tip + 1] = r.name end
    rows[#rows + 1] = { text = format("%s |cff808080%d chains done|r", TICK, #doneChains), tip = tip, strike = true }
  else
    for _, r in ipairs(doneChains) do rows[#rows + 1] = r end
  end
  return rows
end
-- the chain rows in at most `max` rows; wing(q) names another wing a row is marked with
local function fit(m, chains, max, wing)
  local rows
  for level = 0, 2 do
    rows = build(m, level, chains, wing)
    if #rows <= max then return rows end
  end
  local tip = { { title = "Not shown" } }
  for i = max, #rows do tip[#tip + 1] = rows[i].text end
  local more = #rows - max + 1
  for i = #rows, max, -1 do rows[i] = nil end
  rows[max] = { text = format("|cff808080+%d more - hover|r", more), tip = tip }
  return rows
end

-- #1226, #1233: the quests of dungeon `key` the active plans need: what the pool's runs there ask for the plans, in
-- need order (your log's alone are not the plans'). The one source of the tile's plan rows.
local needPool, needMemo = nil, {}
function D.PlanNeeds(key)
  local Pool = DR.PlanPool
  local P = key and Pool and Pool.Get and Pool.Get()
  if not P then return EMPTY end
  if P ~= needPool then needPool, needMemo = P, {} end
  if needMemo[key] then return needMemo[key] end
  local out, seen = {}, {}
  local function add(q)
    q = tonumber(q)
    if q and not seen[q] then seen[q] = true; out[#out + 1] = q end
  end
  for _, x in ipairs(P.tasks) do
    if x.type == "DUNGEON" and x.key == key then
      for _, n in ipairs(x.needs or EMPTY) do
        for _, w in ipairs(n.who or EMPTY) do if not w.log then add(w.q) end end
      end
      for _, q in ipairs(x.wants or EMPTY) do add(q) end
    end
  end
  needMemo[key] = out
  return out
end

-- the short name of the other wing quest q belongs to (data qwing, tools/dungeon.py), nil for this wing or unknown
function D.OtherWing(key, q)
  local dd = D.Data()
  local k = dd and type(dd.qwing) == "table" and dd.qwing[q]
  if not k or k == key then return nil end
  local here, there = D.Entry(key), D.Entry(k)
  if not (here and there and here.instance == there.instance) then return nil end
  local name = tostring(there.name or k)
  return name:match(" %- (.+)$") or (name:gsub(" Blackrock", ""))
end

-- #1226: "Your plans need" (the needed quests not yet done), then "Also here": the other chains, this wing's first.
-- nil when nothing needed is open.
local function planRows(m, need)
  local at = {}
  local function index(model)
    for _, c in ipairs(model.chains) do
      for _, s in ipairs(c.steps) do at[s.q] = at[s.q] or { s = s, c = c } end
    end
  end
  index(m)
  local missing = {}
  for _, q in ipairs(need) do if not at[q] then missing[#missing + 1] = q end end
  if #missing > 0 then index(D.ChainModel(m.key, m.name, missing, {}, { dungeon = true })) end
  local rows, used, count = {}, {}, 0
  for _, q in ipairs(need) do
    local x = at[q]
    if x and x.s.state ~= "done" then
      used[x.c], count = true, count + 1
      local text, short = D.QuestStepText(x.s)
      rows[#rows + 1] = { text = text, short = short, tip = chainTip(x.c), q = q }
    end
  end
  if count == 0 then return nil end
  table.insert(rows, 1, { text = "|cffffd100Your plans need|r" })
  if #rows > K.ROWS then
    local tip = { { title = "Not shown" } }
    for i = K.ROWS, #rows do tip[#tip + 1] = rows[i].text end
    for i = #rows, K.ROWS, -1 do rows[i] = nil end
    rows[K.ROWS] = { text = format("|cff808080+%d more - hover|r", #tip - 1), tip = tip }
  end
  local mine, other = {}, {}
  local function wing(q) return D.OtherWing(m.key, q) end
  for _, c in ipairs(m.chains) do
    if not used[c] then
      local there = true
      for _, s in ipairs(c.steps) do if not wing(s.q) then there = false break end end
      local t = there and other or mine
      t[#t + 1] = c
    end
  end
  for _, c in ipairs(other) do mine[#mine + 1] = c end
  local room = K.ROWS - #rows - 1
  if #mine > 0 and room > 0 then
    rows[#rows + 1] = { text = "|cff808080Also here \194\183 optional|r" }
    for _, r in ipairs(fit(m, mine, room, wing)) do rows[#rows + 1] = r end
  end
  return rows, count
end

function D.QuestTileRows(m, need)
  if type(m) ~= "table" then return {} end
  if need and #need > 0 then
    local rows, count = planRows(m, need)
    if rows then return rows, count end
  end
  if #m.chains == 0 then return { { text = "|cff808080No quests in " .. tostring(m.name) .. "|r" } } end
  return fit(m, m.chains, K.ROWS)
end

-- the caption: "Uldaman quests 4 / 11 done · 2 in log · 1 ready"
function D.QuestTileCaption(m, needed) -- needed (#1226): the caption leads with the plan
  if #m.chains == 0 and not needed then return m.name .. " quests" end
  local t = needed and format("%d needed by your plan \194\183 %d / %d done", needed, m.done, m.total)
    or format("%s quests %d / %d done", m.name, m.done, m.total)
  if m.inlog > 0 then t = t .. format(" \194\183 %d in log", m.inlog) end
  if m.ready > 0 then t = t .. format(" \194\183 %d ready", m.ready) end
  return t
end

-- the dungeon of the tile: the one you are in, else the one picked (dungeon mode), else NOW's DUNGEON step's; nil: none
function D.QuestTileKey(Nav, n)
  local okH, here = pcall(D.Here, D)
  if okH and type(here) == "table" and here.key then return here.key end
  local st = D.State and D:State()
  if st and st.key then return st.key end
  local s = n and n.step and Nav and type(Nav.steps) == "table" and Nav.steps[n.step]
  if type(s) == "table" and s.type == "DUNGEON" and D.StepKey then return D.StepKey(s) end
  return nil
end

-- Called from UI.BuildRows after the NEXT rows and the actions tile (which wins): in dungeon context the step, dungeon and Then
-- rows go and the quest rows take the card; the Use / Hearthstone / how row and the tip (an Equip offer) stay.
function D.QuestTileApply(rows, Nav, n)
  rows.dqStrike, rows.dqGoto = nil, nil
  local m = D.ClassTile and D.ClassTile() -- #767: class mode's list wins
  if not m then
    if rows.nextCaption == "ACTIONS" then return false end -- dungeon mode's actions tile (#175) lists the quests' steps
    local key = D.QuestTileKey(Nav, n)
    if not key then return false end
    local ok
    if D.Memo then ok, m = pcall(D.Memo, "questChains", D.QuestChains, key) else ok, m = pcall(D.QuestChains, key) end
    if not ok then DR:Error("dungeon quest tile", m) return false end
    if type(m) ~= "table" then return false end
  end
  local UI = DR.UI
  rows.ord, rows.short, rows.tips = rows.ord or {}, rows.short or {}, rows.tips or {}
  for _, k in ipairs(UI.STEP_ROWS) do
    if k ~= "next" or rows.nextStep then rows[k], rows.ord[k], rows.short[k], rows.tips[k] = "", nil, nil, nil end
  end
  for _, k in ipairs({ "dungeon", "then" }) do rows[k], rows.ord[k], rows.short[k], rows.tips[k] = "", nil, nil, nil end
  local list, needed, need
  if m.class then list = D.QuestTileRows(m)
  else -- #845: the rows of the same model (a D.Memo hit) and the same plan needs are the ones built for them
    local okN, v = pcall(D.PlanNeeds, m.key)
    if not okN then DR:Error("dungeon tile plan needs", v) end
    need = okN and v or EMPTY
    if D.tileRowsOf ~= m or D.tileNeed ~= need then
      D.tileRowsOf, D.tileNeed, D.tileCapOf = m, need, nil
      D.tileRows, D.tileNeeded = D.QuestTileRows(m, need)
    end
    list, needed = D.tileRows, D.tileNeeded
  end
  local hint = {}
  for _, r in ipairs(m.class and list or EMPTY) do -- #767: say what a click does, once per chain's hover
    if r.q and type(r.tip) == "table" and not hint[r.tip] then
      hint[r.tip] = true
      r.tip[#r.tip + 1] = "|cff8cbfffClick: the way to it becomes NOW (/dr goto quest)|r"
    end
  end
  rows.dqQuest, rows.dqStrike = {}, {}
  for i, k in ipairs(UI.QUEST_ROWS) do
    local r = list[i]
    rows[k], rows.ord[k] = r and r.text or "", nil
    rows.short[k], rows.tips[k] = r and r.short, r and r.tip
    rows.dqQuest[k], rows.dqStrike[k] = r and r.q, r and r.strike or nil
  end
  rows.dqGoto = m.class and true or nil -- #767: a click is /dr goto quest <id>
  local kept = not m.class and D.tileCapOf == m -- #1024: the caption and its hover of the same model, as built for it
  rows.nextCaption = kept and D.tileCap or D.QuestTileCaption(m, needed)
  local all = kept and D.tileAll
  if not all then
    all = { { title = rows.nextCaption } }
    for _, c in ipairs(m.chains) do
      for i, s in ipairs(c.steps) do
        all[#all + 1] = format("%s|cff%s%s|r", i > 1 and "  " or "", COLOR[s.state], tostring(s.name))
      end
    end
    if not m.class then D.tileCapOf, D.tileCap, D.tileAll = m, rows.nextCaption, all end
  end
  rows.tips.nextCaption = all
  rows.questSummary = nil
  return true
end
