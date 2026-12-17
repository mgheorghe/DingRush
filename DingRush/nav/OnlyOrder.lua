-- /dr only, part 2 (#839): the order of the list's steps: least travel time from where you are (nearest neighbour,
-- then 2-opt and or-opt), each step after the ones it needs (a giver before the objectives, the objectives before the hand-in),
-- then the hand-ins at the same NPC or spot together.
local _, DR = ...
local Only = DR.Only
local K = Only.K
local abs, max = math.abs, math.max

-- Nodes 1..n, preds[i] = {j = true} (j comes before i), cost(i, j) the seconds i -> j (i = 0: where you are).
-- -> the order: a list of the nodes
function Only.Order(n, preds, cost)
  local m = {} -- m[i][j], i = 0..n
  for i = 0, n do
    m[i] = {}
    for j = 1, n do if i ~= j then m[i][j] = cost(i, j) or K.FAR_SEC end end
  end
  local placed, order, at = {}, {}, 0
  for _ = 1, n do
    local best, bc
    for i = 1, n do
      if not placed[i] then
        local ok = true
        for p in pairs(preds[i] or {}) do if not placed[p] then ok = false break end end
        if ok and (not bc or m[at][i] < bc) then best, bc = i, m[at][i] end
      end
    end
    if not best then break end -- (a loop in preds: the rest keeps its list order below)
    order[#order + 1], placed[best], at = best, true, best
  end
  for i = 1, n do if not placed[i] then order[#order + 1] = i end end
  local pos, succ = {}, {}
  for k = 1, #order do pos[order[k]] = k end
  for i, ps in pairs(preds) do for p in pairs(ps) do succ[p] = succ[p] or {}; succ[p][i] = true end end
  -- 2-opt on an open path, asymmetric: reverse order[a..b] when it is cheaper and no step in it needs another in it
  local function twoOpt()
    for a = 1, #order - 1 do
      local prev = a > 1 and order[a - 1] or 0
      local fwd, bwd = 0, 0
      for b = a + 1, #order do
        local y = order[b]
        local clash = false
        for p in pairs(preds[y] or {}) do
          local k = pos[p]
          if k and k >= a and k < b then clash = true break end
        end
        if clash then break end -- (every longer segment holds the same pair)
        fwd = fwd + m[order[b - 1]][y]
        bwd = bwd + m[y][order[b - 1]]
        local nxt = order[b + 1]
        local old = m[prev][order[a]] + fwd + (nxt and m[y][nxt] or 0)
        local new = m[prev][y] + bwd + (nxt and m[order[a]][nxt] or 0)
        if new + 0.5 < old then
          local i, j = a, b
          while i < j do order[i], order[j] = order[j], order[i]; i, j = i + 1, j - 1 end
          for k = a, b do pos[order[k]] = k end
          return true
        end
      end
    end
    return false
  end
  -- or-opt: move one step to another gap when it is cheaper and it stays after its needs and before what needs it
  local function orOpt()
    local len = #order
    for k = 1, len do
      local v = order[k]
      local prev, nxt = k > 1 and order[k - 1] or 0, order[k + 1]
      local gain = m[prev][v] + (nxt and (m[v][nxt] - m[prev][nxt]) or 0)
      local lo, hi = 0, len
      for p in pairs(preds[v] or {}) do if pos[p] > lo then lo = pos[p] end end
      for s in pairs(succ[v] or {}) do if pos[s] - 1 < hi then hi = pos[s] - 1 end end
      for g = lo, hi do -- the gap after order[g]
        if g ~= k and g ~= k - 1 then
          local a, b = g > 0 and order[g] or 0, order[g + 1]
          if b == v then b = order[g + 2] end
          local add = m[a][v] + (b and (m[v][b] - m[a][b]) or 0)
          if add + 0.5 < gain then
            table.remove(order, k)
            table.insert(order, g < k and g + 1 or g, v)
            for j = 1, len do pos[order[j]] = j end
            return true
          end
        end
      end
    end
    return false
  end
  for _ = 1, K.PASSES * max(1, #order) do
    if not (twoOpt() or orOpt()) then break end
  end
  return order
end

-- Two steps at the same NPC, else within K.SAME_YD of each other.
local function samePlace(a, b)
  if a.npc and b.npc then return a.npc == b.npc end
  if not (a.map and b.map and a.map == b.map and a.x and b.x) then return false end
  local d = DR.Nav.PointDistance and DR.Nav.PointDistance(a, b)
  if d then return d <= K.SAME_YD end
  return abs(a.x - b.x) < 0.5 and abs(a.y - b.y) < 0.5
end
Only.SamePlace = samePlace

-- The hand-ins at one NPC or spot together: a later one is pulled up behind the first when what it needs is done by
-- then. defs[i] the steps, order as Only.Order gives it. -> the order
function Only.GroupTurnins(defs, preds, order)
  local out, k = {}, 1
  for j = 1, #order do out[j] = order[j] end
  while k <= #out do
    local s = defs[out[k]]
    if s.type == "TURNIN" then
      local at, ready = k, {}
      for j = 1, k do ready[out[j]] = true end
      local j = k + 1
      while j <= #out do
        local i = out[j]
        local t = defs[i]
        local ok = t.type == "TURNIN" and samePlace(s, t)
        if ok then for p in pairs(preds[i] or {}) do if not ready[p] then ok = false break end end end
        if ok and j > at + 1 then
          table.remove(out, j)
          table.insert(out, at + 1, i)
        end
        if ok then at, ready[i] = at + 1, true end
        j = j + 1
      end
      k = at + 1
    else
      k = k + 1
    end
  end
  return out
end

-- #839: a step the data places nowhere is priced as no travel, so it went first: it goes as late as what needs it
-- allows, and its note says why. -> the order
function Only.NoPosLast(defs, preds, order)
  local hasPos = DR.Nav._.hasPos
  local out, held = {}, {}
  for _, i in ipairs(order) do
    if hasPos(defs[i]) then out[#out + 1] = i else held[#held + 1] = i end
  end
  for k = #held, 1, -1 do -- (reverse: a held step that needs another lands behind it)
    local i = held[k]
    local at = #out + 1
    for j = 1, #out do
      if preds[out[j]] and preds[out[j]][i] then at = j break end
    end
    table.insert(out, at, i)
    local a = defs[i]
    if not a.noPos then
      a.noPos = true
      a.note = (a.note and (a.note .. "; ") or "") .. "no spot in the data: left for last"
    end
  end
  return out
end
