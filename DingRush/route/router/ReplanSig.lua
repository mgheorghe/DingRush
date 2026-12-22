-- Replan, part 8b/13 (#526): helpers of a plan install, moved out of ReplanSpot.lua (its size cap): copyPlain, the
-- dungeon prep overlay, a route's signature.
local _, DR = ...
local Router = DR.Router
local Replan = DR.Replan
local floor, type, pairs = math.floor, type, pairs
local tonumber, tostring = tonumber, tostring
local nav = Router._.nav
local QSTEP = Replan._.QSTEP
do
  do
    local function copyPlain(v)
      if type(v) ~= "table" then return v end
      local out = {}
      for k, x in pairs(v) do
        if not (type(k) == "string" and k:sub(1, 1) == "_") then out[k] = copyPlain(x) end
      end
      return out
    end

    -- #171: a new route (a live plan, the planner's back, the plan kept over a /reload) comes without dungeon mode's
    -- prep overlay: while the mode is on, its block goes in front again (Dungeon:EnsurePrep).
    local function dungeonPrep()
      local D = DR.Dungeon
      if not (D and D.EnsurePrep) then return end
      local ok, err = pcall(D.EnsurePrep, D)
      if not ok then DR:Error("live dungeon prep", err) end
    end
    Replan.DungeonPrep = dungeonPrep

    -- The quest steps not done yet, as one string: two plans with the same one are the same plan.
    local function signature(steps, from)
      local N = DR.Nav
      local n = nav()
      local parts = {}
      for j = from or 1, #steps do
        local s = steps[j]
        local q = s.q
        -- #171: dungeon mode's prep overlay (put in again on every new plan) is not the plan's; nor /dr goto's (#216)
        if q and QSTEP[s.type] and not s.dprep and not s.lpGoto and not N.TurnedIn(q) and not (n and n.failed and n.failed[q])
          and not N:Satisfied(s, false, j) then
          parts[#parts + 1] = s.type:sub(1, 1) .. q
        end
        -- new #115: a grind or a dungeon run is a plan too (a grind-only route finished by XP must be replaceable)
        if (s.type == "GRIND" or s.type == "DUNGEON") and not s.dprep and not N:Satisfied(s, false, j) then
          parts[#parts + 1] = s.type:sub(1, 1) .. tostring(s.map) .. ":" .. floor((tonumber(s.x) or 0) / 5) .. ":" .. floor((tonumber(s.y) or 0) / 5)
        end
      end
      return table.concat(parts, " ")
    end
    Replan._.copyPlain, Replan._.dungeonPrep, Replan._.signature = copyPlain, dungeonPrep, signature
  end
end
