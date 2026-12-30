-- Live: which drop rate an item objective starts from (DingRush's own, Questie's, an estimate), and the open item
-- objectives on a mob's tooltip (#1297).
local _, DR = ...
local Live = DR.Live
local min, format, tonumber, type, pairs, ipairs = math.min, string.format, tonumber, type, pairs, ipairs
local tsort, concat = table.sort, table.concat
local qdb, questieRate, npcIDFromGUID = Live._.qdb, Live._.questieRate, Live._.npcIDFromGUID
local fmtPct, fmtRate = Live._.fmtPct, Live._.fmtRate
local PRIOR_N = Live.ObjectiveK.PRIOR_N
local K = {
  RATE_NPCS = 8,  -- an objective's drop sources asked for a rate
  TRY_SEC = 2,  -- s: the mob tooltip is hooked after Questie's, looked for this often ...
  WAIT_SEC = 90,  -- ... this long at most
}
Live.DropTipK = K

-- ItemDB's own rates of an item: dropRates {[npc] = per mille}, dropEst {[npc] = true} where that rate is an estimate.
local function ownRates(item)
  local rates, est = qdb("ItemDB", item, "dropRates"), qdb("ItemDB", item, "dropEst")
  return type(rates) == "table" and rates or nil, type(est) == "table" and est or nil
end

-- One mob's rate for an item: ours, else QuestieDB's, else our estimate. -> p (0-1) or nil, "own" / "questie", estimate
local function mobRate(item, npc, rates, est)
  local v = rates and tonumber(rates[npc])
  if v and v <= 0 then v = nil end
  local guess = v and est and est[npc] and true or false
  if v and not guess then return min(1, v / 1000), "own", false end
  local pct = questieRate(item, npc)
  if pct and pct > 0 then return min(1, pct / 100), "questie", false end
  if v then return min(1, v / 1000), "own", true end
end

-- #1401: one item whose only known source is one creature with one spawn, or a rare or boss: no rate to guess.
function Live:SoleSource(ob)
  if not (ob.item and ob.need == 1) then return false end
  local drops = qdb("ItemDB", ob.item, "npcDrops")
  if type(drops) ~= "table" or #drops ~= 1 then return false end
  for _, f in ipairs({ "objectDrops", "itemDrops", "vendors" }) do
    local other = qdb("ItemDB", ob.item, f)
    if type(other) == "table" and next(other) ~= nil then return false end
  end
  if (tonumber(qdb("NpcDB", drops[1], "rank")) or 0) >= 2 then return true end -- (rare elite, boss, rare)
  local spawns, n = qdb("NpcDB", drops[1], "spawns"), 0
  for _, list in pairs(type(spawns) == "table" and spawns or {}) do
    n = n + (type(list) == "table" and #list or 0)
  end
  return n == 1
end

-- The prior for objective ob of quest q: the route's p (quests[q].obj[i]), else the rate of the mob you're fighting, the
-- hunt's or the first that has one, else an estimate. npc: that mob's rate, then the route's. -> p, pn, source ("route" /
-- "own" / "questie" / "default"), npc, estimate
function Live:ObjectivePrior(q, ob, npc)
  local item, ids = ob.item, ob.npcs or {}
  local r = self.route
  local qi = type(r) == "table" and type(r.quests) == "table" and r.quests[q] or nil
  local spec = type(qi) == "table" and type(qi.obj) == "table" and qi.obj[ob.i] or nil
  if not (type(spec) == "table" and spec.item and tonumber(spec.p)) then spec = nil end
  -- (the planner's own default stands in for no rate: ask the data first)
  local bare = spec and tonumber(spec.p) == DR.DropK.DEFAULT_P and (tonumber(spec.pn) or 0) <= DR.DropK.PRIOR_N
    and (tonumber(spec.k) or 0) == 0
  if spec and not bare and not (npc and item and #ids > 1) then
    return tonumber(spec.p), tonumber(spec.pn) or PRIOR_N, "route"
  end
  local function none() -- nothing asked for has a rate
    if spec then return tonumber(spec.p), tonumber(spec.pn) or PRIOR_N, "route", nil, bare end
  end
  if not item then return none() end
  local order, seen = {}, {}
  local function push(id) if id and not seen[id] then seen[id] = true; order[#order + 1] = id end end
  push(npc)
  local a, hp = self.active, self.hunt and self.hunt.p
  for _, id in ipairs(ids) do
    if a and a.mob and self:NpcName(id) == a.mob then push(id) end
  end
  for _, id in ipairs(ids) do if hp and hp.npc == id then push(id) end end
  for _, id in ipairs(ids) do push(id) end
  local rates, est = ownRates(item)
  local gp, gsrc, gid
  for k, id in ipairs(order) do
    if k > K.RATE_NPCS then break end
    local p, src, guess = mobRate(item, id, rates, est)
    if p and not guess and (not npc or id == npc) then return p, PRIOR_N, src, id, false end
    if p and not gp then gp, gsrc, gid = p, src, id end -- (another mob's rate is a guess for the one asked for)
    if npc and k == 1 and not gp and spec and not bare then return none() end
  end
  if gp then return gp, PRIOR_N, gsrc, gid, true end
  -- no rate at all: the router's guess, only for an item the data says mobs drop
  local drops = qdb("ItemDB", item, "npcDrops")
  if type(drops) ~= "table" or #drops == 0 then return none() end
  local H = DR.Replan and DR.Replan.HUNT
  local p = H and H.Unknown and H.Unknown(drops) or DR.DropK.DEFAULT_P
  return p, PRIOR_N, "default", nil, true
end

-- A mob's tooltip: "Hyjal Venison Cut 0/2: 38%, ~5 kills left, dry 10".
-- The open item objectives npc drops for, by quest and place: { {name, count = "0/2", e = estimate} }.
function Live:MobDrops(npc)
  local out = {}
  for q, open in pairs(type(self.logOpen) == "table" and self.logOpen or {}) do
    for _, ob in ipairs(open) do
      if ob.item and DR.Plain(ob.o and ob.o.type) == "item" then
        for _, id in ipairs(ob.npcs or {}) do
          if id == npc then
            local e = self:DropInfo(q, ob, npc)
            if e.p or e.sole then out[#out + 1] = { q = q, i = ob.i, name = ob.label, count = ob.have .. "/" .. ob.need, e = e } end
            break
          end
        end
      end
    end
  end
  tsort(out, function(a, b) if a.q ~= b.q then return a.q < b.q end return a.i < b.i end)
  return out
end

-- Does a line that names the item (texts: the tooltip's) already show the count ("0/2")? The rate ("38%"; Questie: "[38%]")?
local function countShown(texts, name, count)
  for _, t in ipairs(texts) do
    if t:find(name, 1, true) and t:find("%f[%d]" .. count .. "%f[^%d]") then return true end
  end
  return false
end
local function rateShown(texts, name, rate)
  for _, t in ipairs(texts) do
    if t:find(name, 1, true) then
      for v in t:gmatch("(%d+%.?%d*)%%") do if fmtPct(tonumber(v) / 100) == rate then return true end end
    end
  end
  return false
end

-- One drop's line, without the count and the rate that the game's or Questie's line about the item already shows.
function Live.MobDropLine(d, texts)
  local e, parts = d.e, {}
  if not e.p then -- (a sole source: the count alone, nothing when a line says it already)
    if countShown(texts, d.name, d.count) then return nil end
    return d.name .. " " .. d.count
  end
  local rate = fmtRate(e)
  if not rateShown(texts, d.name, rate) then parts[1] = rate end
  parts[#parts + 1] = format("~%d kill%s left", e.killsLeft, e.killsLeft == 1 and "" or "s")
  if e.dry then parts[#parts + 1] = "dry " .. e.dry end
  return d.name .. (countShown(texts, d.name, d.count) and "" or " " .. d.count) .. ": " .. concat(parts, ", ")
end

local function tipTexts(tt)
  local out = {}
  local name = tt.GetName and DR.Plain(tt:GetName())
  local n = tt.NumLines and tonumber(DR.Plain(tt:NumLines())) or 0
  for i = 1, name and n or 0 do
    local fs = _G[name .. "TextLeft" .. i]
    local t = fs and fs.GetText and DR.Plain(fs:GetText())
    if type(t) == "string" then out[#out + 1] = t end
  end
  return out
end

-- The game hides a mob's GUID in instances and in some fights: no line then.
function Live:OnUnitTooltip(tt, data)
  if tt ~= _G.GameTooltip or DR.U.settings().dropTip == false then return end
  if tt.IsForbidden and tt:IsForbidden() then return end
  data = DR.Plain(data)
  if type(data) ~= "table" or (issecrettable and issecrettable(data)) then return end
  local npc = npcIDFromGUID(data.guid)
  if not npc then return end
  self:ScanLog(GetTime()) -- (kept per quest log change)
  local drops = self:MobDrops(npc)
  if #drops == 0 then return end
  local texts = tipTexts(tt)
  for _, d in ipairs(drops) do
    local line = Live.MobDropLine(d, texts)
    if line then DR.Tip.Line(tt, line) end
  end
end

-- Hooked after Questie's own (it hooks late in its start), so its lines are there to read.
function Live:HookUnitTooltips(waited)
  local TDP, types = _G.TooltipDataProcessor, Enum and Enum.TooltipDataType
  if self.unitHooked or not (TDP and TDP.AddTooltipPostCall and types and types.Unit) then return end
  waited = tonumber(waited) or 0
  local Q = _G.Questie
  if type(Q) == "table" and not Q.started and waited < K.WAIT_SEC then
    C_Timer.After(K.TRY_SEC, DR.Safe("live unit tooltip hook", function() Live:HookUnitTooltips(waited + K.TRY_SEC) end))
    return
  end
  self.unitHooked = true
  TDP.AddTooltipPostCall(types.Unit, DR.Safe("live unit tooltip", function(tt, data) Live:OnUnitTooltip(tt, data) end))
end
