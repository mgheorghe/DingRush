-- Item effects that change one class ability (#961: librams, idols, totems, PvP gloves, class trinkets), by item id.
-- The tooltip's words cannot say them, so each class addon registers its items' rows; as tools/gear_ability.py.
local _, DR = ...
local M = DR.GearMath
local G = M._
local min = math.min

local A = { items = {} }
M.Ability = A

-- rows: { ["item id"] = { { a = ability, f = field, m = "mult" | "add", v = amount, up = a use effect's uptime }, ... } };
-- k = "heal" (health a cast of `a` heals the wearer) or "block" (block value while `a` is up) in place of f and m.
function A.Register(class, rows)
  if type(class) == "string" and type(rows) == "table" then A.items[class] = rows end
end

function A.Of(item, class)
  if item.ab then return item.abc == class and item.ab or nil end -- a set bonus (#1083): its edits come with it
  local rows = A.items[class]
  if not rows or item.bare then return nil end -- bare: a comparison's stats alone
  local id = item.id or (type(item.link) == "string" and item.link:match("item:(%d+)"))
  return id and rows[tostring(id)]
end

local function scaled(e, share)
  if share >= 1 then return e.v end
  if e.f == "cooldown" and e.m == "mult" then return 1 / (1 + share * (1 / (1 + e.v) - 1)) - 1 end -- more casts
  return e.v * share
end

-- The part of all blocks that happen while a block buff (Holy Shield) is up, from its talent row's chance and uptime.
local function blockShare(sh, rows, ranks, name)
  if (sh.block_base or 0) == 0 or (tonumber(ranks[name]) or 0) <= 0 then return 0 end
  for _, row in ipairs(rows) do
    for _, e in ipairs(row.name == name and row.effect or {}) do
      if e.kind == "rating" and e.stat == "block" then
        local up, pts = tonumber(e.uptime) or 1, tonumber(e.per_rank) or 0
        return min(1, up * (sh.block_base + pts * (1 - up)) / sh.block_base)
      end
    end
  end
  return 0
end

-- The worn items' ability effects on the sheet: edits beside the talents', block value, healing a second.
function A.Apply(sh, char, ctx, purpose, rows, ranks)
  local late, copied
  local items = char.items or {}
  if DR.GearSets then items = DR.GearSets.With(items, char.owned, G.kn(ctx).TARGET_PLAYER, char.noBonus) end
  items = G.with_race(items, char)
  for _, it in ipairs(items) do
    for _, e in ipairs(A.Of(it, char.class) or {}) do
      if e.k then
        late = late or {}
        late[#late + 1] = e
      else
        if not copied then
          local all = {}
          for i, x in ipairs(sh.edits or {}) do all[i] = x end
          sh.edits, copied = all, true
        end
        local share = e.up and e.up * G.kn(ctx).USE_SITUATIONAL or 1
        sh.edits[#sh.edits + 1] = { e.a, e.f, e.m, scaled(e, share) }
      end
    end
  end
  for _, e in ipairs(late or {}) do
    if e.k == "block" then sh.block_value = sh.block_value * (1 + e.v * blockShare(sh, rows, ranks, e.a))
    else sh.shield_ps = (sh.shield_ps or 0) + e.v * G.casts_per_s(char, sh, ctx, purpose, e.a) end
  end
end
