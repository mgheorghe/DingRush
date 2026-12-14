-- DingRush: dungeon value by role (#120): what you can group as and the minutes until a dungeon group stands ready.
-- A tank or healer finds a group fast, a dps may wait 30 min. Each search is measured ('gw' and 'gq' records).
-- Every unit or chat value goes through DR.Plain; handlers run under DR:On's pcall.

local _, DR = ...

local R = { size = 0 }
DR.RoleWait = R

local floor, max, min = math.floor, math.max, math.min
local format, tonumber, tostring, type, pairs, ipairs, pcall, select = string.format, tonumber, tostring, type, pairs,
  ipairs, pcall, select

local ROLES = { "tank", "healer", "dps" }
local CHANNELS = { "queue", "chat", "social" }
-- Minutes to a ready dungeon group per channel and role (the same table as tools/role.py), ESTIMATES until measured:
-- queue = the dungeon queue, chat = LFG chat and the group board, social = guild and friends.
local PRIOR = {
  queue = { tank = 2, healer = 5, dps = 20 },
  chat = { tank = 3, healer = 6, dps = 25 },
  social = { tank = 30, healer = 30, dps = 30 },
}
local CHANNEL_OF = { queue = "queue", board = "chat", chat = "chat", guild = "social", friend = "social",
  invite = "social" }
local T = {
  K = 3,  -- pseudo-groups behind the base wait
  FLOOR_MIN = 1,
  CAP_MIN = 90,
  HOUR_MIN = 0.5,
  HOUR_MAX = 2,
  FULL = 5,
  CHAT_WINDOW = 1800,  -- s: a party this long after your last LFG line came from chat
  SAMPLE_MAX = 40,  -- own searches kept
  SAMPLE_CAP = 3 * 3600,
  ROLES_SEC = 5,
}
R.K = T
local SPEC_ROLES = {
  WARRIOR = { protection = "tank", arms = "dps", fury = "dps" },
  PALADIN = { protection = "tank", holy = "healer", retribution = "dps" },
  DRUID = { feral = "tank+dps", guardian = "tank", balance = "dps", restoration = "healer" },
  PRIEST = { holy = "healer", discipline = "healer", shadow = "dps" },
  SHAMAN = { restoration = "healer", enhancement = "dps", elemental = "dps" },
}
R.PRIOR, R.ROLES, R.CHANNELS = PRIOR, ROLES, CHANNELS

local function now() return GetTime and GetTime() or 0 end
local unpack = table.unpack or unpack
local function pack(...) return { n = select("#", ...), ... } end
-- fn(...) under pcall, every result through DR.Plain (nil for a secret); nothing when it throws
local function plain(fn, ...)
  if type(fn) ~= "function" then return nil end
  local res = pack(pcall(fn, ...))
  if not res[1] then return nil end
  for i = 2, res.n do res[i] = DR.Plain(res[i]) end
  return unpack(res, 2, res.n)
end

-- "tank+healer", "Tank / Heal", {"tank"} -> { tank = true, healer = true }; nil for auto or nothing.
function R.Parse(v)
  if type(v) == "table" then
    local parts = {}
    for k, x in pairs(v) do parts[#parts + 1] = tostring(x == true and k or x) end
    v = table.concat(parts, " ")
  end
  if type(v) ~= "string" then return nil end
  v = v:lower()
  local out, any = {}, false
  if v:find("tank", 1, true) then out.tank, any = true, true end
  if v:find("heal", 1, true) then out.healer, any = true, true end
  if v:find("dps", 1, true) or v:find("damage", 1, true) then out.dps, any = true, true end
  return any and out or nil
end

-- { tank = true, healer = true } -> "tank+healer" (always tank, healer, dps order).
function R.Join(set)
  local parts = {}
  for _, r in ipairs(ROLES) do if type(set) == "table" and set[r] then parts[#parts + 1] = r end end
  return table.concat(parts, "+")
end

-- The settings page's roles (a set: main role and dual-spec role), or nil while the role is on auto; second:
-- the dual-spec role alone when it is set with the main role on auto.
function R.Setting()
  local set
  if type(DR.Roles) == "function" then
    local ok, s = pcall(DR.Roles)
    if ok and type(s) == "table" and next(s) ~= nil then set = s end
  end
  if set then return set end
  local r2 = type(DR.Pref) == "function" and DR.Pref("role2") or nil
  return nil, (r2 == "tank" or r2 == "healer" or r2 == "dps") and r2 or nil
end

-- The roles of a class's talent tree ("Feral Combat" -> tank and dps); dps for a class without SPEC_ROLES; nil when
-- the tree isn't known.
function R.SpecRoles(class, spec)
  local t = SPEC_ROLES[tostring(class or ""):upper()]
  if not t then return { dps = true } end
  local s = tostring(spec or ""):lower():gsub("[%s%-_]+", " ")
  for name, roles in pairs(t) do
    if s == name or s:find(name, 1, true) then return R.Parse(roles) end
  end
  return nil
end

-- One talent tab: name, points spent. Classic returns name, texture, points; later clients id, name,
-- description, icon, points.
local function tabInfo(tab, group)
  if type(GetTalentTabInfo) ~= "function" then return nil end
  local res = pack(pcall(GetTalentTabInfo, tab, false, false, group))
  if not res[1] then return nil end
  for i = 2, res.n do res[i] = DR.Plain(res[i]) end
  if type(res[2]) == "number" and type(res[3]) == "string" then return res[3], tonumber(res[6]) or 0 end
  if type(res[2]) == "string" then return res[2], tonumber(res[4]) or 0 end
  return nil
end

-- The talent tree with the most points of each talent group: { "Protection", "Holy" } (a group with no
-- points has no entry), and whether the character has two groups (dual spec).
function R.Talents()
  local groups = tonumber((plain(GetNumTalentGroups))) or tonumber((plain(GetNumSpecGroups))) or 1
  groups = max(1, min(2, groups))
  local tabs = tonumber((plain(GetNumTalentTabs))) or 3
  local out = {}
  for g = 1, groups do
    local best, pts = nil, 0
    for tab = 1, min(4, tabs) do
      local name, p = tabInfo(tab, g)
      if name and p > pts then best, pts = name, p end
    end
    if best then out[#out + 1] = best end
  end
  return out, groups >= 2
end

-- #157: the talent tree with the most points in the active talent group ("Retribution"), or nil with no
-- points spent or no talent API. The gear advisor weighs stats for it.
function R.ActiveTree()
  local g = tonumber((plain(GetActiveTalentGroup))) or tonumber((plain(GetActiveSpecGroup))) or 1
  local tabs = tonumber((plain(GetNumTalentTabs))) or 3
  local best, pts = nil, 0
  for tab = 1, min(4, tabs) do
    local name, p = tabInfo(tab, g)
    if name and p > pts then best, pts = name, p end
  end
  return best
end

-- A client with specializations instead of talent trees: the active one's role, as a set, or nil.
local SPEC_API_ROLE = { TANK = "tank", HEALER = "healer", DAMAGER = "dps" }
local function specApiRole()
  local i = plain(GetSpecialization)
  if type(i) ~= "number" then return nil end
  local r = plain(GetSpecializationRole, i)
  r = type(r) == "string" and SPEC_API_ROLE[r] or nil
  return r and { [r] = true } or nil
end

local function classFile()
  local _, c = UnitClass("player")
  c = DR.Plain(c)
  return type(c) == "string" and c or nil
end

local function dataChar()
  local D = DR.Dungeon
  if not (D and D.Char) then return nil end
  local ok, c = pcall(D.Char)
  return ok and type(c) == "table" and c or nil
end

-- The roles you group as (a set), their source, the talent trees read and dual spec; cached ROLES_SEC. In order: the
-- settings page (#119; prefs.role2, the dual-spec role, adds to the talents' roles while the role is on auto), the
-- talents (SPEC_ROLES, both groups; a spec client: the active spec's role), the planner's profile, then dps.
function R:Roles()
  local t = now()
  if self.roles and t - (self.rolesT or -1e9) < T.ROLES_SEC then return self.roles, self.rolesSrc, self.specs, self.dual end
  local set, extra = R.Setting()
  local src
  local specs, dual = {}, false
  local okT, a, b = pcall(R.Talents)
  if okT and type(a) == "table" then specs, dual = a, b and true or false end
  if set then
    src = "setting"
  else
    local cls = classFile()
    for _, name in ipairs(specs) do
      local rs = R.SpecRoles(cls, name)
      if rs then
        set = set or {}
        for r in pairs(rs) do set[r] = true end
      end
    end
    if not set then set = specApiRole() end
    if set then
      src = "talents"
    else
      local c = dataChar()
      set = c and (R.Parse(c.roles) or R.Parse(c.role)) or nil
      if set then src = "plan" else set, src = (R.SpecRoles(cls, "") or { dps = true }), "class" end
      if not next(set) then set = { dps = true } end
    end
    if extra and not set[extra] then -- the dual-spec role of the settings page, with the main role on auto
      local both = { [extra] = true }
      for r in pairs(set) do both[r] = true end
      set = both
    end
  end
  self.roles, self.rolesSrc, self.specs, self.dual, self.rolesT = set, src, specs, dual, t
  return set, src, specs, dual
end

-- Roles may have changed (the setting, talents, a spec swap): read again and record them when different.
function R:Changed()
  self.rolesT = nil
  if DR.Dungeon then DR.Dungeon.waitT = nil end
  local set, src, specs, dual = self:Roles()
  local txt = R.Join(set)
  if txt ~= self.recorded then
    self.recorded = txt
    DR:Rec("rl", txt, src == "setting" and "setting" or "auto", specs and specs[1] or "", dual and 1 or 0)
  end
  return set, src
end

---------------------------------------------------------------------------
-- The wait table
---------------------------------------------------------------------------
local function dataWait()
  local d = _G.DingRushDungeons
  local w = type(d) == "table" and d.wait
  return type(w) == "table" and w or nil
end

local function ownSamples()
  local lg = DingRushLog
  local l = type(lg) == "table" and type(lg.live) == "table" and lg.live.groupWait
  return type(l) == "table" and l or nil
end

local function bestPrior(set)
  local best
  for _, r in ipairs(ROLES) do
    if type(set) == "table" and set[r] and (not best or PRIOR.queue[r] < PRIOR.queue[best]) then best = r end
  end
  return best or "dps"
end

-- minutes[channel][role]: DingRushDungeons.wait (the planner's, else PRIOR) with your own searches since it was made
-- (DingRushLog.live.groupWait): (K x base + minutes waited) / (K + groups formed), within FLOOR_MIN..CAP_MIN.
function R:Table()
  local dw = dataWait()
  local made = dw and tonumber(dw.made) or 0
  local base = dw and type(dw.channels) == "table" and dw.channels or nil
  local out = {}
  for _, c in ipairs(CHANNELS) do
    out[c] = {}
    for _, r in ipairs(ROLES) do
      local b = base and type(base[c]) == "table" and tonumber(base[c][r]) or PRIOR[c][r]
      local sec, n = 0, 0
      for _, s in ipairs(ownSamples() or {}) do
        if type(s) == "table" and s.ch == c and s.role == r and (tonumber(s.t) or 0) > made then
          sec = sec + (tonumber(s.sec) or 0)
          if s.ok then n = n + 1 end
        end
      end
      out[c][r] = max(T.FLOOR_MIN, min(T.CAP_MIN, (T.K * b + sec / 60) / (T.K + n)))
    end
  end
  return out
end

-- The crowd model's wait multiplier for this hour of the day (1 without it).
function R.HourFactor(hour)
  local dw = dataWait()
  local h = dw and type(dw.hours) == "table" and dw.hours or nil
  if not h then return 1 end
  if not hour then
    local ok, d = pcall(date, "*t")
    hour = ok and type(d) == "table" and tonumber(d.hour) or nil
  end
  local f = hour and tonumber(h[floor(hour) % 24 + 1]) or nil
  if not f then return 1 end
  return max(T.HOUR_MIN, min(T.HOUR_MAX, f))
end

local function partyN()
  local n = tonumber((plain(GetNumGroupMembers))) or 0
  return max(0, floor(n))
end

-- The dungeon queue's state: mode ("queued", "proposal", "lfgparty", ...) of the first category that has one.
function R.QueueMode()
  if type(GetLFGMode) ~= "function" then return nil end
  for cat = 1, 6 do
    local mode = plain(GetLFGMode, cat)
    if type(mode) == "string" and mode ~= "" then return mode, cat end
  end
  return nil
end

-- The queue's own numbers: { tank, healer, dps, mine, average (seconds; nil when unknown), name, queued }.
function R.QueueStats(cat)
  if type(GetLFGQueueStats) ~= "function" then return nil end
  local res = pack(pcall(GetLFGQueueStats, cat or 1))
  if not res[1] or not DR.Plain(res[2]) then return nil end
  for i = 2, res.n do res[i] = DR.Plain(res[i]) end
  local function sec(v) v = tonumber(v); return v and v > 0 and v or nil end
  return { name = type(res[12]) == "string" and res[12] or nil, average = sec(res[13]), tank = sec(res[14]),
    healer = sec(res[15]), dps = sec(res[16]), mine = sec(res[17]), queued = tonumber(res[18]) }
end

-- Minutes to a dungeon group for your roles (or `set`), the role that gets it, the channel, and why: the best over
-- roles and channels times the hour factor ("model"); in the queue with its own estimate, that less the time queued
-- when shorter ("queue estimate"); in a full party, none ("party").
function R:Wait(set)
  if not set and partyN() >= T.FULL then return 0, bestPrior((self:Roles())), "party", "party" end
  set = set or (self:Roles())
  local tab = self:Table()
  local f = R.HourFactor()
  local bestW, bestR, bestC
  for _, r in ipairs(ROLES) do
    if set[r] then
      for _, c in ipairs(CHANNELS) do
        local w = max(T.FLOOR_MIN, min(T.CAP_MIN, tab[c][r] * f))
        if not bestW or w < bestW then bestW, bestR, bestC = w, r, c end
      end
    end
  end
  if not bestW then bestW, bestR, bestC = PRIOR.queue.dps, "dps", "queue" end
  local s = self.search
  if s and s.t.queue and s.est and s.est.mine and R.QueueMode() == "queued" then
    local left = (s.est.mine - (now() - s.t.queue)) / 60
    if left < bestW then return max(T.FLOOR_MIN, left), bestR, "queue", "queue estimate" end
  end
  return bestW, bestR, bestC, "model"
end

-- "as tank: a group in ~2 min"
function R.Label(w, role)
  w = tonumber(w) or 0
  if w <= 0 then return "your party is ready" end
  return format("as %s: a group in ~%d min", tostring(role or "dps"), max(1, floor(w + 0.5)))
end

-- search = { t = { queue, board, chat = GetTime() the looking began }, last (the newest chat line), roles,
--            what, kind, via, joined, ch, wait, est }
local function begin()
  local s = R.search
  if not s then
    s = { t = {}, roles = R.Join((R:Roles())) }
    R.search = s
  end
  return s
end

local function dungeonNamed(text)
  local D = DR.Dungeon
  local d = D and D.Data and D.Data()
  if not (d and type(text) == "string") then return nil end
  local t = " " .. text:lower():gsub("[%p%s]+", " ") .. " "
  for _, e in ipairs(d.list) do
    local n = tostring(e.name or ""):lower():gsub("^the ", ""):gsub("[%p%s]+", " ")
    if #n >= 4 and t:find(n, 1, true) then return e.name end
  end
  return nil
end

-- You started looking on a channel (queue, board, chat). Nothing while a finished search's party lasts.
function R:Look(ch, what, kind, roles)
  if self.done or partyN() >= T.FULL then return nil end
  local s = begin()
  local t = now()
  s.t[ch] = s.t[ch] or t
  if ch == "chat" then s.last = t end
  if roles and roles ~= "" then s.roles = roles end
  if what and not s.what then s.what = what end
  if kind and not s.kind then s.kind = kind end
  return s
end

local function remember(ch, roles, sec, ok)
  local c = CHANNEL_OF[ch]
  if not c or sec < 0 or sec > T.SAMPLE_CAP then return end
  local lg = DingRushLog
  if type(lg) ~= "table" then return end
  lg.live = type(lg.live) == "table" and lg.live or {}
  lg.live.groupWait = type(lg.live.groupWait) == "table" and lg.live.groupWait or {}
  local l = lg.live.groupWait
  l[#l + 1] = { t = time and time() or 0, ch = c, role = bestPrior(R.Parse(roles)), sec = floor(sec + 0.5), ok = ok and true or false }
  while #l > T.SAMPLE_MAX do table.remove(l, 1) end
end

-- The search ended: one 'gw' record, and (a dungeon group) one sample for the wait table (read by tools/ingest.py, role.py).
-- A search runs from: the queue turning "queued", a board application, your LFG chat line or invite whisper (within
-- CHAT_WINDOW), else guild, friend or invite; to: the party formed.
function R:Finish(outcome)
  local s = self.search
  if not s then return nil end
  self.search = nil
  local t = now()
  local n = partyN()
  local ch = s.ch or (s.t.queue and "queue") or (s.t.board and "board") or (s.t.chat and "chat") or "invite"
  local wait = s.wait
  if not s.joined then
    if outcome == "expired" then wait = (s.last or t) - (s.t.chat or t)
    elseif s.t[ch] then wait = t - s.t[ch] end
  end
  local form = s.joined and not s.atOnce and (t - s.joined) or nil
  local kind = s.kind
  if not kind then
    -- new #130: a party made by invites, guild or friends outside an instance, with nothing naming a dungeon, is an
    -- open-world group (a quest's cave), not a dungeon search
    local inside = DR.Situation and DR.Situation().instance
    local social = (ch == "invite" or ch == "guild" or ch == "friend") and (s.what == nil or s.what == "") and not inside
    kind = (outcome == "entered" or (n >= T.FULL and not social) or ch == "queue" or ch == "board") and "dungeon" or "quest"
  end
  local okH, d = pcall(date, "*t")
  local hour = okH and type(d) == "table" and tonumber(d.hour) or nil
  DR:Rec("gw", ch, s.roles or "", wait and floor(wait + 0.5) or nil, form and floor(form + 0.5) or nil, outcome, n,
    s.what or "", kind, hour, (DR.Pos()))
  if kind == "dungeon" and outcome ~= "expired" then
    remember(ch, s.roles, (wait or 0) + (form or 0), outcome == "formed" or outcome == "full" or outcome == "entered")
  end
  self.done = n >= 2 or nil
  self.last = { ch = ch, wait = wait, form = form, outcome = outcome, kind = kind, roles = s.roles, what = s.what }
  if DR.Dungeon then DR.Dungeon.waitT = nil end
  return self.last
end

-- Who the party is made of, for a party no search led to: guild, friend or invite.
local function socialChannel()
  local guild, friend = false, false
  for i = 1, 4 do
    local u = "party" .. i
    if plain(UnitExists, u) then
      if plain(UnitIsInMyGuild, u) then guild = true end
      local guid = plain(UnitGUID, u)
      local F = C_FriendList
      if type(guid) == "string" and F and type(F.IsFriend) == "function" then
        local ok, is = pcall(F.IsFriend, guid)
        if ok and DR.Plain(is) then friend = true end
      end
    end
  end
  return guild and "guild" or (friend and "friend" or "invite")
end

-- The party changed size.
function R:OnRoster()
  local n = partyN()
  local prev = self.size or 0
  self.size = n
  if not self.ready then return end -- before login: the party you logged in with is not a search
  local t = now()
  if n >= 2 and prev < 2 then
    if self.done then return end
    local s = begin()
    local mode = R.QueueMode()
    local ch = s.via
    if not ch and s.t.queue and mode and mode ~= "queued" then ch = "queue" end
    if not ch and s.t.chat and t - (s.last or s.t.chat) <= T.CHAT_WINDOW then ch = "chat" end
    if not ch and s.t.board and not s.t.queue then ch = "board" end
    if not ch then ch = socialChannel() end
    s.ch, s.joined = ch, t
    s.wait = s.t[ch] and (t - s.t[ch]) or nil
    if n >= T.FULL then
      s.atOnce = true
      self:Finish(ch == "queue" and "formed" or "full")
    end
  elseif n >= T.FULL and prev < T.FULL then
    local s = self.search
    if s and s.joined then self:Finish("full") end
  elseif n < 2 and prev >= 2 then
    local s = self.search
    if s and s.joined then self:Finish("disband") end
    self.done = nil
  end
end

-- You walked into an instance with the party still forming: that is the run starting.
function R:OnWorld()
  local s = self.search
  if not (s and s.joined) then return end
  local inside, kind = false, nil
  if type(IsInInstance) == "function" then inside, kind = IsInInstance() end
  inside, kind = DR.Plain(inside), DR.Plain(kind)
  if not inside or (kind and kind ~= "party" and kind ~= "raid" and kind ~= "scenario") then return end
  local name = plain(GetInstanceInfo)
  if type(name) == "string" and name ~= "" then s.what = name end
  s.kind = "dungeon"
  self:Finish("entered")
end

-- The dungeon queue changed (queued, a proposal, left).
function R:OnQueue()
  local mode, cat = R.QueueMode()
  local prev = self.mode
  self.mode = mode
  if mode == "queued" then
    local st = R.QueueStats(cat)
    if prev ~= "queued" then
      local _, tank, healer, dps = plain(GetLFGRoles)
      local roles = R.Join({ tank = tank and true or nil, healer = healer and true or nil, dps = dps and true or nil })
      self:Look("queue", st and st.name or nil, "dungeon", roles ~= "" and roles or nil)
    end
    local s = self.search
    if s and s.t.queue and st and (st.tank or st.healer or st.dps or st.mine) then
      if not s.est then
        DR:Rec("gq", st.tank, st.healer, st.dps, st.mine, st.average, st.name or "")
      end
      s.est = st
      if st.name and not s.what then s.what = st.name end
    end
  elseif prev == "queued" and not mode then
    local s = self.search
    if s and s.t.queue and not s.joined and not s.via then
      if s.t.chat or s.t.board then s.t.queue = nil else self:Finish("left") end
    end
  end
  if DR.Dungeon then DR.Dungeon.waitT = nil end
end

-- The queue's group is made (everyone accepted).
function R:OnProposal()
  local s = self.search
  if not (s and s.t.queue) then return end
  local t = now()
  s.via = "queue"
  if partyN() >= 2 and s.joined then -- queued as a party: the queue filled it
    s.ch, s.wait, s.atOnce = "queue", t - s.t.queue, true
    self:Finish("formed")
  end
end

local LFG_WORDS = { "lfg", "lfm", "lf%dm", "lf %dm", "looking for", "lf tank", "lf heal", "lf dps", "need tank",
  "need heal", "need dps", "%f[%a]inv%f[%A]", "invite" }
function R.IsLooking(text)
  if type(text) ~= "string" then return false end
  local t = text:lower()
  for _, w in ipairs(LFG_WORDS) do if t:find(w) then return true end end
  return false
end

-- Your own chat line (a channel, or a whisper you sent): looking for a group?
function R:OnOwnChat(text, author, isWhisper)
  text = DR.Plain(text)
  if type(text) ~= "string" then return nil end
  if not isWhisper then
    author = DR.Plain(author)
    local me = plain(UnitName, "player")
    if type(author) ~= "string" or type(me) ~= "string" then return nil end
    local short = author:gsub("^%d+:", ""):gsub("%-.*$", "")
    if short ~= me then return nil end
  end
  if not R.IsLooking(text) then return nil end
  local what = dungeonNamed(text)
  return self:Look("chat", what, what and "dungeon" or nil)
end

-- The group board: an application went out, or was accepted.
function R:OnBoard(status)
  status = DR.Plain(status)
  if status == "applied" or status == "listed" then
    self:Look("board", nil, "dungeon")
  elseif status == "inviteaccepted" then
    local s = self.search
    if s and s.t.board then s.via = "board" end
  end
end

-- A chat search with nothing coming of it ends CHAT_WINDOW after your last line.
function R:Tick()
  local s = self.search
  if s and not s.joined and s.t.chat and not s.t.queue and not s.t.board
    and now() - (s.last or s.t.chat) > T.CHAT_WINDOW then
    self:Finish("expired")
  end
end

function R:Reset()
  self.search, self.done, self.mode, self.last, self.roles, self.rolesT, self.recorded = nil, nil, nil, nil, nil, nil, nil
  self.size = partyN()
end

---------------------------------------------------------------------------
-- /dr role
---------------------------------------------------------------------------
local function srcWords(src, specs, dual)
  if src == "setting" then return "your setting" end
  if src == "talents" then
    return format("your talents (%s)%s", table.concat(specs or {}, " and "), dual and ", dual spec" or "")
  end
  if src == "plan" then return "the planner's profile" end
  return "your class"
end

function R:Describe()
  local set, src, specs, dual = self:Roles()
  local w, role, ch, why = self:Wait()
  local lines = { format("Role: %s (from %s)", R.Join(set):gsub("%+", " + "), srcWords(src, specs, dual)) }
  if why == "party" then
    lines[#lines + 1] = "Dungeon group: your party is full"
  else
    lines[#lines + 1] = format("Dungeon group %s%s", R.Label(w, role),
      why == "queue estimate" and " (the queue's own estimate)" or format(" (%s)", ch == "social" and "guild or friends"
        or (ch == "chat" and "LFG chat or the group board" or "the dungeon queue")))
  end
  local tab = self:Table()
  for _, c in ipairs(CHANNELS) do
    lines[#lines + 1] = format("  %s: tank ~%d min, healer ~%d min, dps ~%d min", c == "social" and "guild / friends"
      or (c == "chat" and "LFG chat / board" or "dungeon queue"), floor(tab[c].tank + 0.5), floor(tab[c].healer + 0.5),
      floor(tab[c].dps + 0.5))
  end
  return lines
end

DR.commands.role = function(rest)
  rest = tostring(rest or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if rest ~= "" then
    if type(DR.SetPref) ~= "function" then DR.Print("the settings aren't loaded") return end
    if rest == "auto" or rest == "off" or rest == "reset" then
      DR.SetPref("role", nil)
      DR.SetPref("role2", nil)
    else
      local set = R.Parse(rest)
      if not set then
        DR.Print("/dr role auto | tank | healer | dps | tank+healer (a main role, and a dual-spec role after the +)")
        return
      end
      -- the main role is the first one named, the dual-spec role the second (two at most)
      local order = {}
      for _, r in ipairs(ROLES) do
        local at = set[r] and (rest:find(r == "healer" and "heal" or r, 1, true) or rest:find("damage", 1, true))
        if at then order[#order + 1] = { r = r, at = at } end
      end
      table.sort(order, function(a, b) return a.at < b.at end)
      DR.SetPref("role", order[1] and order[1].r or nil)
      DR.SetPref("role2", order[2] and order[2].r or nil)
    end
    R:Changed()
  end
  for _, l in ipairs(R:Describe()) do DR.Print(l) end
end

---------------------------------------------------------------------------
-- Events
---------------------------------------------------------------------------
DR:On("GROUP_ROSTER_UPDATE", function() R:OnRoster() end)
DR:On("PLAYER_ENTERING_WORLD", function() R:OnWorld() end)
for _, ev in ipairs({ "LFG_UPDATE", "LFG_QUEUE_STATUS_UPDATE", "LFG_PROPOSAL_SHOW", "LFG_PROPOSAL_FAILED" }) do
  DR:On(ev, function() R:OnQueue() end)
end
DR:On("LFG_PROPOSAL_SUCCEEDED", function() R:OnProposal(); R:OnQueue() end)
DR:On("LFG_LIST_APPLICATION_STATUS_UPDATED", function(_, _, status) R:OnBoard(status) end)
DR:On("LFG_LIST_ACTIVE_ENTRY_UPDATE", function(_, created) if DR.Plain(created) then R:OnBoard("listed") end end)
DR:On("CHAT_MSG_CHANNEL", function(_, text, author) R:OnOwnChat(text, author) end)
DR:On("CHAT_MSG_WHISPER_INFORM", function(_, text) R:OnOwnChat(text, nil, true) end)
for _, ev in ipairs({ "CHARACTER_POINTS_CHANGED", "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_TALENT_UPDATE" }) do
  DR:On(ev, function() if not (InCombatLockdown and InCombatLockdown()) then R:Changed() end end)
end
-- #119's settings page changed the role
if type(DR.OnPrefChange) == "function" then
  DR.OnPrefChange(function(k) if k == "role" or k == "role2" then R:Changed() end end)
end

-- The router's hook (Replan.PEN.Of charges it for a dungeon quest, #119): seconds to find a group. A dungeon run:
-- the wait your roles have now; an open-world group quest: nil (a duo for an elite has no role slots; the router's
-- default).
function DR.GroupWait(kind)
  if kind ~= "dungeon" then return nil end
  local ok, w = pcall(R.Wait, R)
  if not ok then DR:Error("group wait", w) return nil end
  w = tonumber(w)
  return w and w * 60 or nil
end

DR:On("PLAYER_LOGIN", function()
  R.size, R.ready = partyN(), true
  if C_Timer and C_Timer.After then C_Timer.After(5, DR.Safe("role login", function() R:Changed(); R:OnQueue() end)) end
  if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(30, DR.Safe("role tick", function() R:Tick() end)) end
end)
