-- DingRush movement by mode (#623): DR.Move.Seconds(segments, who, level, opts), a leg's seconds over its land, water
-- and indoor stretches: mounted on land when the stretch pays the cast, on foot indoors, swimming in water.
local _, DR = ...
local Mv = {}
DR.Move = Mv

-- K: base speeds (yd/s), the mount's cast and the dismount (s), Aquatic Form, and the break-even multiplier
local K = { RUN = 7, SWIM = 4.722, MOUNT_CAST = 3, DISMOUNT = 0.5, AQUATIC = 1.5, AQUATIC_LVL = 16, AQUATIC_CAST = 0,
  MOUNT_PAY = 1 }
Mv.K = K

local function norm(s) return s and (string.upper(tostring(s)):gsub("%s", "")) or nil end

-- the yards a land stretch must exceed before mounting pays: d/foot = cast + d/mount, times MOUNT_PAY
function Mv.BreakEven(foot, mount, cast)
  cast = cast or K.MOUNT_CAST
  if not (mount and foot and mount > foot) then return math.huge end
  return K.MOUNT_PAY * cast * foot * mount / (mount - foot)
end

-- swim speed for who at level: Aquatic Form (druid) multiplies it; no land factor reaches the water. who.aquatic (the
-- live druid: the form is known) wins over the level, which the planner's imagined druid goes by (quest done at it).
function Mv.SwimSpeed(who, level, swim)
  local s = swim or K.SWIM
  if type(who) ~= "table" or norm(who.class) ~= "DRUID" then return s end
  local has = who.aquatic
  if has == nil then has = (tonumber(level) or 0) >= K.AQUATIC_LVL end
  if has then
    s = s * K.AQUATIC
  end
  return s
end
local function aquatic(who, level) return Mv.SwimSpeed(who, level, 1) > 1 end

-- segments: { { kind = "land"|"water"|"indoor", yards = n }, ... }; who and level as SpeedMod.Factor's; opts: run (base
-- yd/s), mount (yd/s, nil = none), mounted (starts mounted), swim, cast. Returns the seconds and the mounted state at the end.
function Mv.Seconds(segments, who, level, opts)
  opts = opts or {}
  local run, mount, cast = opts.run or K.RUN, opts.mount, opts.cast or K.MOUNT_CAST
  local swim, mounted, shifted = Mv.SwimSpeed(who, level, opts.swim), opts.mounted and mount and true or false, false
  local SM, sec = DR.SpeedMod, 0
  for _, sg in ipairs(segments or {}) do
    local d, kind = tonumber(sg.yards) or 0, sg.kind or "land"
    if d > 0 then
      if kind == "water" then
        if mounted then sec, mounted = sec + K.DISMOUNT, false end
        if not shifted and aquatic(who, level) then sec, shifted = sec + K.AQUATIC_CAST, true end
        sec = sec + d / swim
      else
        shifted = false
        local indoor = kind == "indoor"
        if indoor and mounted then sec, mounted = sec + K.DISMOUNT, false end
        local f = SM and SM.Factor and SM.Factor(who, level, { indoors = indoor, sec = d / run }) or 1
        local foot = run * f
        if not indoor and mount and not mounted and d > Mv.BreakEven(foot, mount, cast) then
          sec, mounted = sec + cast, true
        end
        sec = sec + d / (mounted and mount or foot)
      end
    end
  end
  return sec, mounted
end
