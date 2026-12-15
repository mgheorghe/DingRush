-- Live, part 12/13 (#153): the gold line of the budget planner (#79, B10).
local _, DR = ...
local Live = DR.Live
local tonumber, tostring, type, ipairs = tonumber, tostring, type, ipairs
-- #79: the gold line from route.budget (emit.py, from plan.py's budget block: target, curve = {{level, gold, lo, hi}}, milestones,
-- skips, next saving, income). B:Line(route) -> text, colour, short ("Dual spec at 40: 12g of 58g, on track", or ahead / behind / short), in the
-- tip row's rotation; B:TipLines(route): its hover. The gold held back for the plan's buys ahead (#146, Nodes.ReserveLine) is a hover row.
DR.Budget = {}
do
  local B = DR.Budget
  local floor, format, abs, max = math.floor, string.format, math.abs, math.max
  local tonumber, tostring, type, ipairs = tonumber, tostring, type, ipairs
  local DOT = " \194\183 "
  local DASH = "\226\128\147"
  local SIGMA = 2.563 -- P90 - P10 of a normal band, in sd

  -- copper -> "12g 40s" / "45s" / "30c"
  function B.Money(c)
    c = floor(tonumber(c) or 0)
    local neg = c < 0
    c = abs(c)
    local g, s, cc = floor(c / 10000), floor(c % 10000 / 100), c % 100
    local t
    if g > 0 then t = s > 0 and format("%dg %ds", g, s) or format("%dg", g)
    elseif s > 0 then t = format("%ds", s)
    else t = format("%dc", cc) end
    return neg and ("-" .. t) or t
  end
  -- copper -> rounded "12g" / "45s" / "30c"
  function B.Short(c)
    c = tonumber(c) or 0
    local a = abs(c)
    if a >= 10000 then return format("%dg", floor(c / 10000 + 0.5)) end
    if a >= 100 then return format("%ds", floor(c / 100 + 0.5)) end
    return format("%dc", floor(c + 0.5))
  end

  function B.Data(route)
    local b = type(route) == "table" and route.budget or nil
    if type(b) == "table" and type(b.target) == "table" and tonumber(b.target.level) then return b end
    return nil
  end

  -- What the milestone is called: "Dual spec", "Mount + Dual spec", "Training"
  function B.Name(b)
    local n = b.target.names
    if type(n) == "table" and #n > 0 then return table.concat(n, " + ") end
    return "Level " .. tostring(b.target.level)
  end

  -- Planned gold (and its sd) at a fractional level: between the curve's points; before the first point from
  -- the start gold at level0.
  function B.CurveAt(b, lvl)
    if not lvl then return nil end
    local pts = { { level = tonumber(b.level0) or 1, gold = tonumber(b.start) or 0, sd = 0 } }
    for _, c in ipairs(type(b.curve) == "table" and b.curve or {}) do
      local lo, hi = tonumber(c.lo), tonumber(c.hi)
      pts[#pts + 1] = { level = tonumber(c.level) or 0, gold = tonumber(c.gold) or 0, sd = (lo and hi) and (hi - lo) / SIGMA or nil }
    end
    local tgt = b.target
    local L0, LM = pts[1].level, tonumber(tgt.level) or pts[#pts].level
    local function sdOf(p)
      if p.sd then return p.sd end
      local f = (LM > L0) and (p.level - L0) / (LM - L0) or 1
      return (tonumber(tgt.sd) or 0) * max(0, f)
    end
    if lvl <= pts[1].level then return pts[1].gold, 0 end
    for i = 2, #pts do
      local a, c = pts[i - 1], pts[i]
      if lvl <= c.level then
        local f = (lvl - a.level) / max(1e-6, c.level - a.level)
        return a.gold + f * (c.gold - a.gold), sdOf(a) + f * (sdOf(c) - sdOf(a))
      end
    end
    local last = pts[#pts]
    return last.gold, sdOf(last)
  end

  -- The player's level with the XP bar's fraction (nil when it can't be read, e.g. a secret value).
  function B.Level()
    local L = DR.Plain(UnitLevel and UnitLevel("player"))
    if type(L) ~= "number" then return nil end
    local x, m = DR.Plain(UnitXP and UnitXP("player")), DR.Plain(UnitXPMax and UnitXPMax("player"))
    if type(x) == "number" and type(m) == "number" and m > 0 then return L + x / m end
    return L
  end

  function B.Have()
    local m = DR.Plain(GetMoney and GetMoney())
    return type(m) == "number" and m or nil
  end

  -- Ranks the plan leaves out from here to the milestone
  function B.SkipsAhead(b, lvl)
    local n = 0
    for _, s in ipairs(type(b.skips) == "table" and b.skips or {}) do
      local l = tonumber(s.level)
      if l and l > floor(lvl or 0) and l <= (tonumber(b.target.level) or 60) then n = n + 1 end
    end
    return n
  end

  -- {text, short, color, status, have, need, plan, sd} or nil
  function B:Status(route, have, lvl)
    local b = B.Data(route)
    if not b then return nil end
    have, lvl = have or B.Have(), lvl or B.Level()
    if not (have and lvl) then return nil end
    local tgt = b.target
    local M, need = tonumber(tgt.level), tonumber(tgt.need) or 0
    local out = { short = format("%s %d: %s/%s", B.Name(b), M, B.Short(have), B.Short(need)), have = have, need = need }
    local txt
    if lvl >= M then
      if have >= need then out.status, txt, out.color = "ready", "ready", "40ff40"
      else out.status, txt, out.color = "short", "~" .. B.Short(need - have) .. " to go", "ffb060" end
    else
      local plan, sd = B.CurveAt(b, lvl)
      sd = max(sd or 0, 0.05 * (plan or 0), 2000)
      out.plan, out.sd = plan, sd
      local nskip = B.SkipsAhead(b, lvl)
      if plan and have < plan - sd then
        out.status, txt, out.color = "behind", "behind ~" .. B.Short(plan - have), "ffb060"
      elseif plan and have > plan + sd then
        out.status, txt, out.color = "ahead", "ahead ~" .. B.Short(have - plan), "40ff40"
      elseif (tonumber(tgt.short) or 0) > 0 then
        out.status, out.color = "short", "ffd060"
        txt = "short ~" .. B.Short(tgt.short)
          .. (nskip > 0 and format(": skipping %d rank%s", nskip, nskip == 1 and "" or "s") or "")
          .. (tonumber(tgt.late) and format(", ~%.1f", tgt.late) or "")
      else
        out.status, txt, out.color = "track", "on track", "a0d8a0"
      end
    end
    out.text = format("%s at %d: %s of %s", B.Name(b), M, B.Short(have), B.Short(need)) .. DOT .. txt
    return out
  end

  -- #146: the reserve (Nodes.ReserveLine) or nil
  function B.Reserve()
    local N = DR.Nodes
    if not (N and N.ReserveLine) then return nil end
    local ok, r = pcall(N.ReserveLine)
    return ok and type(r) == "table" and r or nil
  end

  -- #779: the epic mount at 60 when wanted (Plan.GoalReserve): {level, need, have, earn, held, short, text, color,
  -- shortText} or nil. short = what neither the way there, the mail-in nor your gold covers.
  function B.Goal(have, lvl)
    local Pl, M = DR.Plan, DR.Model
    if not (Pl and Pl.GoalReserve and M and M.GOAL) then return nil end
    have, lvl = have or B.Have(), lvl or B.Level()
    if not (have and lvl) then return nil end
    local ok, held, gi = pcall(Pl.GoalReserve, lvl, have)
    if not (ok and type(gi) == "table" and tonumber(gi.need)) then return nil end
    local L, short = M.GOAL.LEVEL, max(0, (tonumber(gi.short) or 0) - have)
    local g = { level = L, need = gi.need, have = have, earn = gi.earn, held = tonumber(held) or 0, short = short }
    g.text = format("Epic mount at %d: %s of %s", L, B.Short(have), B.Short(gi.need)) .. DOT .. "held "
      .. B.Short(g.held) .. DOT .. (short > 0 and "short ~" .. B.Short(short) or "on track")
    g.color = short > 0 and "ffd060" or "a0d8a0"
    g.shortText = format("Epic %d: %s/%s", L, B.Short(have), B.Short(gi.need))
    return g
  end

  -- the goal's hover rows
  local function goalRows(out, g)
    out[#out + 1] = { head = format("Epic mount at %d", g.level) }
    out[#out + 1] = { "Needed (with training)", B.Money(g.need) }
    out[#out + 1] = { "Earned on the way", B.Money(g.earn) }
    out[#out + 1] = { "Held now", B.Money(g.held) }
    out[#out + 1] = { "Still short", g.short > 0 and B.Money(g.short) or "none" }
  end

  function B:Line(route)
    local s = self:Status(route)
    local g = B.Goal()
    if g then -- #779: the goal's line unless the route's own milestone is still ahead
      local b, lvl = B.Data(route), B.Level()
      local M = b and tonumber(b.target.level)
      if s and M == g.level then return s.text .. DOT .. "held " .. B.Short(g.held), s.color, s.short end
      if not s or (lvl and M and lvl >= M) then return g.text, g.color, g.shortText end
    end
    if not s then
      local r = B.Reserve()
      if r then return r.text, r.color, r.short end
      return nil
    end
    return s.text, s.color, s.short
  end

  -- Hover lines (DR.Tip.Lines): the numbers behind the line
  function B:TipLines(route)
    local b = B.Data(route)
    local r = B.Reserve()
    local g = B.Goal()
    if not b then
      if not (r or g) then return nil end
      local out = { { title = g and "Gold plan: epic mount" or "Gold held back for the plan's buys" } }
      if g then out[#out + 1] = { "Now", B.Money(g.have) }; goalRows(out, g) end
      if r then
        if g then out[#out + 1] = { head = "Held back for the plan's buys" }
        elseif r.have then out[#out + 1] = { "Now", B.Money(r.have) } end
        for _, p in ipairs(r.parts) do out[#out + 1] = { tostring(p.text), B.Money(p.cost) } end
        out[#out + 1] = { "Total", B.Money(r.total) }
      end
      return out
    end
    local tgt = b.target
    local M = tonumber(tgt.level)
    local out = { { title = format("Gold plan: %s at %d", B.Name(b), M) } }
    local s = self:Status(route)
    if s then
      out[#out + 1] = { "Now", B.Money(s.have) }
      if s.plan then
        out[#out + 1] = { "Plan at this level", format("%s (%s%s%s)", B.Money(s.plan), B.Short(s.plan - s.sd), DASH,
          B.Short(s.plan + s.sd)) }
      end
    end
    out[#out + 1] = { head = "Needed at " .. M }
    for _, m in ipairs(type(b.milestones) == "table" and b.milestones or {}) do
      if m.want and tonumber(m.level) == M then
        local v = (tonumber(m.cost) or 0) > 0 and B.Money(m.cost) or "free"
        if type(m.assumed) == "table" and #m.assumed > 0 then v = v .. " (assumed)" end
        out[#out + 1] = { tostring(m.name or m.what), v }
      end
    end
    out[#out + 1] = { "Training at " .. M, B.Money(tgt.train) }
    if (tonumber(tgt.owed) or 0) > 0 then out[#out + 1] = { "Training still owed", B.Money(tgt.owed) } end
    out[#out + 1] = { "Total", B.Money(tgt.need) }
    if r then out[#out + 1] = { "Held back for the plan's buys", B.Money(r.total) } end -- #146
    local band = tonumber(tgt.p50) and format("%s (P10 %s, P90 %s)", B.Money(tgt.p50), B.Short(tgt.p10), B.Short(tgt.p90))
      or B.Money(tgt.gold)
    out[#out + 1] = { "Planned at " .. M, band }
    if (tonumber(tgt.short) or 0) > 0 then
      -- #87: the route ahead covers only its share of the gap (its hours over the hours to the milestone)
      local leg = tonumber(tgt.legShort)
      out[#out + 1] = { note = format("Short ~%s before the savings%s%s.", B.Short(tgt.short),
        (leg and leg > 0 and leg < tonumber(tgt.short)) and format("; this route covers ~%s of it", B.Short(leg)) or "",
        tonumber(tgt.late) and format("; met at ~%.1f", tgt.late) or "") }
    elseif tgt.status == "band" then
      out[#out + 1] = { note = "A little under, inside the band: the route is planned for XP alone." }
    end
    if g then goalRows(out, g) end
    out[#out + 1] = { gap = true }
    local lvl = B.Level()
    for _, c in ipairs(type(b.curve) == "table" and b.curve or {}) do
      if lvl and tonumber(c.level) and c.level > lvl + 0.5 and c.level % 2 == 0 then
        out[#out + 1] = { "Next checkpoint", format("expect %s at %d", B.Short(c.gold), c.level) }
        break
      end
    end
    local inc = type(b.income) == "table" and b.income or nil
    if inc then
      out[#out + 1] = { "Income per hour", format("%s (quests %s, loot %s)", B.Short((tonumber(inc.quest) or 0)
        + (tonumber(inc.loot) or 0)), B.Short(inc.quest), B.Short(inc.loot)) }
      out[#out + 1] = { "Upkeep per hour", B.Short(inc.upkeep) }
    end
    local nx = type(b.next) == "table" and b.next or nil
    if nx and (not lvl or (tonumber(nx.level) or 0) > floor(lvl)) then
      out[#out + 1] = { "Next saving", format("skip %s %s at %s: %s", tostring(nx.name), tostring(nx.rank or ""),
        tostring(nx.level), B.Money(nx.cost)) }
    end
    if tonumber(b.minPerGold) then
      out[#out + 1] = { "Gold is worth", format("~%s min of play per gold", tostring(b.minPerGold)) }
    end
    local names = {}
    for _, sk in ipairs(type(b.skips) == "table" and b.skips or {}) do
      if tonumber(sk.level) and (not lvl or sk.level > floor(lvl)) and #names < 6 then
        names[#names + 1] = format("%s %s (%d)", tostring(sk.name), tostring(sk.rank or ""), sk.level)
      end
    end
    if #names > 0 then out[#out + 1] = { note = "Planned skips: " .. table.concat(names, ", ") } end
    return out
  end
end

-- #79 B6: at a trainer, the planned skips due by your level that you haven't learned (IsPlayerSpell), once per
-- visit in chat: "Budget: skip Frost Resistance Aura 1 (no leveling value) - 1g toward Dual spec at 40".
do
  local B = DR.Budget
  function B:TrainerSkips(route, level)
    local b = B.Data(route)
    level = tonumber(level)
    if not (b and level) then return {} end
    local out = {}
    for _, s in ipairs(type(b.skips) == "table" and b.skips or {}) do
      local id = tonumber(s.spell)
      if id and tonumber(s.level) and s.level <= level then
        local known = false
        if IsPlayerSpell then
          local ok, v = pcall(IsPlayerSpell, id)
          known = ok and DR.Plain(v) == true
        end
        if not known then out[#out + 1] = s end
      end
    end
    return out
  end
  function B:TrainerText(route, level)
    local b = B.Data(route)
    local list = self:TrainerSkips(route, level)
    if not b or #list == 0 then return nil end
    local parts, saved = {}, 0
    for _, s in ipairs(list) do
      parts[#parts + 1] = string.format("%s %s (%s)", tostring(s.name), tostring(s.rank or ""), tostring(s.why or "budget"))
      saved = saved + (tonumber(s.cost) or 0)
    end
    return string.format("Budget: skip %s - %s toward %s at %d", table.concat(parts, ", "), B.Money(saved), B.Name(b),
      tonumber(b.target.level) or 40)
  end
  DR:On("TRAINER_SHOW", function()
    local Nav = DR.Nav
    local lvl = DR.Plain(UnitLevel and UnitLevel("player"))
    local txt = Nav and type(lvl) == "number" and B:TrainerText(Nav.route, lvl)
    if txt then DR.Print(txt) end
  end)
end

