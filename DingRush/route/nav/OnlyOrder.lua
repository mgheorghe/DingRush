-- /dr only, part 2 (#839): the order of the list's steps: least travel time from where you are (nearest neighbour,
-- then 2-opt and or-opt; a plan code's segment also ends at its anchor, #911), each step after the ones it needs (a
-- giver before the objectives, the objectives before the hand-in), then the hand-ins at the same NPC or spot together.
local _, DR = ...
local Only = DR.Only
local K = Only.K
local abs, max = math.abs, math.max

-- Nodes 1..n, preds[i] = {j = true} (j comes before i), cost(i, j) the seconds i -> j (i = 0: where you are; j = n + 1:
-- the end the path must reach when anchored, #911, else the path ends anywhere). -> the order: a list of the nodes
function Only.Order(n, preds, cost, anchored)
  local m, E = {}, n + 1 -- m[i][j], i = 0..n
  for i = 0, n do
    m[i] = {}
    for j = 1, anchored and E or n do if i ~= j then m[i][j] = cost(i, j) or K.FAR_SEC end end
  end
  local function leg(i, j) -- (j nil: past the last step, the anchor or nothing)
    if j then return m[i][j] end
    return anchored and m[i][E] or 0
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
        local old = m[prev][order[a]] + fwd + leg(y, nxt)
        local new = m[prev][y] + bwd + leg(order[a], nxt)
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
  -- or-opt: move a chain of steps (order[k..k+L-1]) to another gap when it is cheaper and it stays after its needs and
  -- before what needs it
  local function move(k, L)
    local len = #order
    local v, w = order[k], order[k + L - 1]
    local prev, nxt = k > 1 and order[k - 1] or 0, order[k + L]
    local gain = m[prev][v] + leg(w, nxt) - leg(prev, nxt)
    local lo, hi, inside = 0, len, {}
    for x = k, k + L - 1 do inside[order[x]] = true end
    for x = k, k + L - 1 do
      for p in pairs(preds[order[x]] or {}) do if not inside[p] and pos[p] > lo then lo = pos[p] end end
      for s in pairs(succ[order[x]] or {}) do if not inside[s] and pos[s] - 1 < hi then hi = pos[s] - 1 end end
    end
    for g = lo, hi do -- the gap after order[g]
      if g < k - 1 or g > k + L - 1 then
        local a, b = g > 0 and order[g] or 0, order[g + 1]
        local add = m[a][v] + leg(w, b) - leg(a, b)
        if add + 0.5 < gain then
          local chain = {}
          for x = 1, L do chain[x] = table.remove(order, k) end
          local at = g < k and g + 1 or g - L + 1
          for x = 1, L do table.insert(order, at + x - 1, chain[x]) end
          for j = 1, len do pos[order[j]] = j end
          return true
        end
      end
    end
    return false
  end
  -- one step first (#839), then chains of 2 and 3 and a run at one spot (#911: a quest's steps at one NPC move together)
  local function orOpt()
    local len = #order
    for L = 1, 4 do
      for k = 1, len do
        local n = L
        if L == 4 then
          n = 1
          while k + n <= len and m[order[k + n - 1]][order[k + n]] == 0 do n = n + 1 end
          if n <= 3 then n = 0 end
        end
        if n > 0 and k + n - 1 <= len and move(k, n) then return true end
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
