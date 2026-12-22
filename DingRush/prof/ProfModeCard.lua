-- Profession mode card (#827): while /dr profession is on, the NEXT card shows the profession: skill, session, the arrow and
-- the mats in bags + bank. PMC.Model is pure (tests: block_profmode827.lua); PMC.Apply puts its rows where the dungeon tile's go.
local _, DR = ...
local Live = DR.Live
local PM = DR.ProfMode
local floor, max, min = math.floor, math.max, math.min
local format, tostring, tonumber, type, pairs, ipairs = string.format, tostring, tonumber, type, pairs, ipairs

local PMC = {}
DR.ProfModeCard, PM.Card = PMC, PMC

-- Items a profession's work gives besides the node items: {item id, name, skill it comes at}. Ids and names from the ItemDB
-- export (data/att .../exports/ItemDB.lua); the skill is the ore or beast tier it comes with (sort order only).
local EXTRA = {
  Mining = {
    { 2840, "Copper Bar", 1 },        -- smelted from Copper Ore
    { 2841, "Bronze Bar", 65 },       -- copper + tin
    { 3576, "Tin Bar", 65 },          -- Tin Ore
    { 2842, "Silver Bar", 75 },       -- Silver Ore
    { 3575, "Iron Bar", 125 },        -- Iron Ore
    { 3577, "Gold Bar", 155 },        -- Gold Ore
    { 3859, "Steel Bar", 175 },       -- iron + coal
    { 3860, "Mithril Bar", 175 },     -- Mithril Ore
    { 6037, "Truesilver Bar", 230 },  -- Truesilver Ore
    { 11371, "Dark Iron Bar", 230 },  -- Dark Iron Ore
    { 12359, "Thorium Bar", 245 },    -- Thorium Ore
    { 2835, "Rough Stone", 1 },       -- Copper veins
    { 2836, "Coarse Stone", 65 },     -- Tin and Silver veins
    { 2838, "Heavy Stone", 125 },     -- Iron and Gold veins
    { 7912, "Solid Stone", 175 },     -- Mithril veins
    { 12365, "Dense Stone", 230 },    -- Truesilver and Thorium veins
    { 774, "Malachite", 1 },          -- gems from the veins, by tier
    { 818, "Tigerseye", 65 },
    { 1210, "Shadowgem", 75 },
    { 1206, "Moss Agate", 125 },
    { 1705, "Lesser Moonstone", 125 },
    { 1529, "Jade", 155 },
    { 3864, "Citrine", 175 },
    { 7909, "Aquamarine", 230 },
    { 7910, "Star Ruby", 230 },
    { 12361, "Blue Sapphire", 245 },
    { 12364, "Huge Emerald", 245 },
    { 12799, "Large Opal", 245 },
    { 12800, "Azerothian Diamond", 245 },
  },
  Skinning = {
    { 2934, "Ruined Leather Scraps", 1 }, -- the lowest beasts
    { 783, "Light Hide", 1 },
    { 2318, "Light Leather", 1 },
    { 4232, "Medium Hide", 100 },
    { 2319, "Medium Leather", 100 },
    { 4235, "Heavy Hide", 150 },
    { 4234, "Heavy Leather", 150 },
    { 8169, "Thick Hide", 200 },
    { 4304, "Thick Leather", 200 },
    { 8171, "Rugged Hide", 250 },
    { 8170, "Rugged Leather", 250 },
  },
}
PMC.EXTRA = EXTRA

-- The mined ores' item names by item id (the ItemDB export; Live.NODE_NAME names the veins, not the ore).
local ORE = { [2770] = "Copper Ore", [2771] = "Tin Ore", [2772] = "Iron Ore", [2775] = "Silver Ore", [2776] = "Gold Ore",
  [3858] = "Mithril Ore", [7911] = "Truesilver Ore", [10620] = "Thorium Ore", [11370] = "Dark Iron Ore",
  [4278] = "Lesser Bloodstone Ore", [3340] = "Incendicite Ore", [5833] = "Indurium Ore" }

local RANKS = { { 225, "Artisan" }, { 150, "Expert" }, { 75, "Journeyman" }, { 0, "Apprentice" } }
function PMC.RankName(rank)
  for _, r in ipairs(RANKS) do if (rank or 0) >= r[1] then return r[2] end end
  return "Apprentice"
end

local cache = {}
-- The profession's item list: {id, name, req} (node items from Live.NODE_ITEM by their lowest node, then EXTRA).
function PMC.Items(prof)
  if cache[prof] then return cache[prof] end
  local out, at = {}, {}
  local gm = prof == "Mining" and "Mining" or prof == "Herbalism" and "Herb Gathering" or nil
  local reqs = gm and Live.REQ and Live.REQ[gm] or {}
  for node, item in pairs(gm and Live.NODE_ITEM or {}) do
    local req = reqs[node]
    local mine = node < 400
    if req and (mine == (prof == "Mining")) then
      local e = at[item]
      local name = ORE[item] or Live.NODE_NAME[node] or ("item " .. item)
      if not e then e = { id = item, name = name, req = req }; at[item] = e; out[#out + 1] = e
      elseif req < e.req then e.req, e.name = req, name end
    end
  end
  for _, x in ipairs(EXTRA[prof] or {}) do
    if not at[x[1]] then out[#out + 1] = { id = x[1], name = x[2], req = x[3] } end
  end
  cache[prof] = out
  return out
end

-- The count of an item: total with the bank, or bags only.
function PMC.Count(id, bank)
  local f = C_Item and C_Item.GetItemCount or GetItemCount
  local v = f and f(id, bank and true or false)
  return type(v) == "number" and v or 0
end

local function skillOf(m)
  local sk = Live.skills and Live.skills[m.prof]
  return sk and sk.rank or 0, sk and sk.max
end

-- The session snapshot of mode m: skill, counts of every item (with the bank), nodes or beasts, the start time.
function PMC.Start(m)
  local items = {}
  for _, it in ipairs(PMC.Items(m.prof)) do items[it.id] = PMC.Count(it.id, true) end
  m.sess = { t0 = time(), rank0 = skillOf(m), items = items, n = 0 }
  return m.sess
end

-- A node mined or a beast skinned in the mode.
function PMC.Gathered(prof)
  local m = PM.mode
  if prof == "Herb Gathering" then prof = "Herbalism" end
  if m and prof == m.prof then
    m.sess = m.sess or PMC.Start(m)
    m.sess.n = m.sess.n + 1
  end
end

local function dur(sec)
  sec = max(0, floor(sec or 0))
  if sec < 3600 then return format("%d min", floor(sec / 60)) end
  return format("%d h %d min", floor(sec / 3600), floor(sec % 3600 / 60))
end

-- st = {prof, rank, max, sess = {t0, rank0, items, n}, now, status, tail, items = {{id, name, req}}, count(id, bank), slots}
-- -> {caption, rows = {{text, tip?}}, tip = {lines}}. Mats: the ones you have, the tier at your skill first.
function PMC.Model(st)
  local prof, rank, s = st.prof, st.rank or 0, st.sess or {}
  local cap = st.max or 300
  local caption = format("%s %d/%d %s", prof:upper(), rank, cap, PMC.RankName(rank))
  local rows = {}
  rows[1] = { text = format("Skill %d / %d%s", rank, cap, st.tail and (" \194\183 " .. st.tail) or "") }
  rows[2] = { text = format("Session +%d skill \194\183 %d %s \194\183 %s", rank - (s.rank0 or rank), s.n or 0,
    prof == "Skinning" and "beasts" or "nodes", dur((st.now or 0) - (s.t0 or st.now or 0))) }
  rows[3] = { text = "Now: " .. tostring(st.status or "working it out") }
  local mats = {}
  for _, it in ipairs(st.items) do
    local total, bags = st.count(it.id, true), st.count(it.id, false)
    if total > 0 then
      local gain = total - ((s.items or {})[it.id] or total)
      local t = format("%s %d%s", it.name, bags, gain ~= 0 and format(" (%+d)", gain) or "")
      if total > bags then t = t .. format(" \194\183 bank %d", total - bags) end
      mats[#mats + 1] = { text = t, req = it.req, name = it.name }
    end
  end
  table.sort(mats, function(a, b)
    local au, bu = a.req <= rank, b.req <= rank
    if au ~= bu then return au end
    if a.req ~= b.req then return au and a.req > b.req or (not au and a.req < b.req) end
    return a.name < b.name
  end)
  local free = max(0, (st.slots or 8) - #rows)
  local tip = { { title = caption }, rows[1].text, rows[2].text, rows[3].text }
  for _, mt in ipairs(mats) do tip[#tip + 1] = mt.text end
  if #mats <= free then
    for _, mt in ipairs(mats) do rows[#rows + 1] = { text = mt.text } end
  else
    for i = 1, max(0, free - 1) do rows[#rows + 1] = { text = mats[i].text } end
    rows[#rows + 1] = { text = format("+%d more - hover", #mats - max(0, free - 1)), tip = tip }
  end
  return { caption = caption, rows = rows, tip = tip }
end

-- UI.BuildRows: the card in the quest rows while the mode is on (profession mode wins over class mode and the dungeon tile).
function PMC.Apply(rows, Nav, n)
  local m = PM.mode
  if not m then return false end
  local UI = DR.UI
  m.sess = m.sess or PMC.Start(m)
  local rank, mx = skillOf(m)
  local mod = PMC.Model({ prof = m.prof, rank = rank, max = mx, sess = m.sess, now = time(), status = PM.status, tail = PM.tail,
    items = PMC.Items(m.prof), count = PMC.Count, slots = #UI.QUEST_ROWS })
  rows.ord, rows.short, rows.tips = rows.ord or {}, rows.short or {}, rows.tips or {}
  for _, k in ipairs(UI.STEP_ROWS) do
    if k ~= "next" or rows.nextStep then rows[k], rows.ord[k], rows.short[k], rows.tips[k] = "", nil, nil, nil end
  end
  for _, k in ipairs({ "dungeon", "then" }) do rows[k], rows.ord[k], rows.short[k], rows.tips[k] = "", nil, nil, nil end
  rows.dqQuest, rows.dqStrike, rows.dqGoto = {}, {}, nil
  for i, k in ipairs(UI.QUEST_ROWS) do
    local r = mod.rows[i]
    rows[k], rows.ord[k] = r and r.text or "", nil
    rows.short[k], rows.tips[k] = nil, r and r.tip
  end
  rows.nextCaption, rows.tips.nextCaption = mod.caption, mod.tip
  rows.questSummary, rows.profCard = nil, true
  return true
end
