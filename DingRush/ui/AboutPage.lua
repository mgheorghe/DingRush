-- AboutPage, part 1/2 (#644): the About page's content as a pure function (versions, credits, licences, links, the
-- share line); AboutPageView.lua draws it. Links are text to copy: an addon can't open a browser.
local _, DR = ...
local About = {}
DR.About = About
local tostring, type, pcall, ipairs = tostring, type, pcall, ipairs

About.K = {
  WEBSITE = "https://dingrush.artistrywonder.com",
  ISSUES = "https://github.com/mgheorghe/DingRush/issues",
  DISCORD = "https://discord.gg/qXewfjdYQB",   -- the permanent invite; empty hides the line
}

local function meta(addon, field)
  local C = _G.C_AddOns
  local f = type(C) == "table" and C.GetAddOnMetadata or _G.GetAddOnMetadata
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, addon, field)
  return ok and type(v) == "string" and v ~= "" and v or nil
end

local function loaded(addon)
  local C = _G.C_AddOns
  local f = type(C) == "table" and C.IsAddOnLoaded or _G.IsAddOnLoaded
  if type(f) ~= "function" then return false end
  local ok, v = pcall(f, addon)
  return ok and v and true or false
end

-- What the page reads from the game: the input of Build.
function About.Gather()
  local info
  if type(DR.DataInfo) == "function" then
    local ok, r = pcall(DR.DataInfo)
    if ok and type(r) == "table" then info = r end
  end
  info = info or {}
  local atlas, data = info.atlasBuild or DR.ATLAS_BUILD, info.dataBuild
  if not data then
    data = meta("DingRush_Data", "X-DingRush-Digest") or meta("DingRush_Data", "X-DingRush-Built")
  end
  local share = DR.Survey and DR.Survey.ITEMS and true or false
  local on = false
  if share then
    for _, it in ipairs(DR.Survey.ITEMS) do if not it.off and DR.Survey.On(it.key) then on = true end end
  end
  return { version = DR.version or DR.VERSION, atlas = atlas, data = data, community = info.community,
    report = type(DR.commands) == "table" and DR.commands.report ~= nil, questie = loaded("Questie"),
    gpl = loaded("DingRush_Data"), att = meta("DingRush_Data", "X-License-ATT") ~= nil, canShare = share, share = on,
    k = About.K }
end

local function plain(v) return v ~= nil and tostring(v) or "not installed" end

-- The page as sections { title =, lines = { ... }, copy = true when the lines are links }.
function About.Build(i)
  i = i or {}
  local k = i.k or About.K
  local out = {}
  local function add(title, lines, copy) out[#out + 1] = { title = title, lines = lines, copy = copy } end
  local v = { "DingRush " .. plain(i.version), "Atlas build: " .. plain(i.atlas),
    "Data build: " .. plain(i.data) }
  local c = i.community
  if type(c) == "table" and c.date then
    v[#v + 1] = ("Community data: %s%s"):format(tostring(c.date), c.chars and (", " .. tostring(c.chars) .. " characters") or "")
  end
  add("Versions", v)
  local cr = { "Questie: read at run time" .. (i.questie and "" or " (not loaded)"),
    "Warcraft Wiki: the facts behind the hints" }
  if i.gpl then
    -- #772: AllTheThings only when the data plugin was built with it (its toc's X-License-ATT; never a public build)
    cr[#cr + 1] = i.att and "cMaNGOS classic-db and AllTheThings: the data plugin" or "cMaNGOS classic-db: the data plugin"
  end
  cr[#cr + 1] = "LibDeflate: the text compression"
  add("Credits", cr)
  local lic = { "The addon code: MIT", "The data DingRush makes: CC0-1.0" }
  if i.gpl then lic[#lic + 1] = "The data plugin: GPL-3.0" end
  add("Licences", lic)
  local links = { "Issues: " .. tostring(k.ISSUES or ""), "Website: " .. tostring(k.WEBSITE or "") }
  if type(k.DISCORD) == "string" and k.DISCORD ~= "" then links[#links + 1] = "Discord: " .. k.DISCORD end
  add("Links (click a line, Ctrl+C)", links, true)
  if i.canShare then
    add("Sharing", { i.share and "Sharing is on." or "Sharing is off.",
      "What is shared: world facts you saw, as text you copy yourself (CC0). The addon never sends anything.",
      i.report and "/dr share builds the text; /dr report makes the play-data report."
        or "/dr share builds the text." })
  end
  return out
end

-- The sections as plain lines (the page's text, the tests).
function About.Lines(sections)
  local t = {}
  for _, s in ipairs(sections) do
    t[#t + 1] = s.title
    for _, l in ipairs(s.lines) do t[#t + 1] = "  " .. l end
  end
  return t
end

-- The share checkbox: every default-on survey item together.
function About.SetShare(on)
  local S = DR.Survey
  if not (S and S.ITEMS) then return false end
  for _, it in ipairs(S.ITEMS) do if not it.off then S.Set(it.key, on) end end
  return true
end
