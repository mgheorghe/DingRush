-- Share, the prompt and the string (#268): /dr share packs world facts (data/share/Facts.lua) into a DRW1
-- the player copies. The addon never sends it. Upload, Later and Never ask again; the facts are CC0.
local _, DR = ...

local Share = DR.Share or {}
DR.Share = Share

local type, tostring, format = type, tostring, string.format
local random, concat = math.random, table.concat

Share.LICENCE = "CC0-1.0"
local PROMPT = "Share world facts to check the world copy? Quest, NPC, object and item ids, positions, levels, "
  .. "XP, drops and times. Nothing of your character, account, guild, realm or chat. "
  .. "What you contribute is public domain (CC0), the same as DingRush's recorded data. "
  .. "DingRush cannot send it: Upload puts a text in a box, and you copy it yourself."

local function say(msg) DR.Print(msg) end

local function inCombat()
  return (InCombatLockdown and InCombatLockdown()) or (UnitAffectingCombat and UnitAffectingCombat("player")) or false
end

local function now()
  return type(time) == "function" and time() or 0
end

-- A random id, not derived from the account: one player's facts are counted once, and can be deleted by this id.
function Share.NewInstall()
  local s = {}
  for i = 1, 16 do s[i] = format("%x", random(0, 15)) end
  return concat(s)
end

function Share.State()
  if type(DingRushDB) ~= "table" then return nil end
  local s = DingRushDB.share
  if type(s) ~= "table" then s = {}; DingRushDB.share = s end
  if type(s.install) ~= "string" or not s.install:match("^%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x%x$") then
    s.install = Share.NewInstall()
  end
  s.install = s.install:lower()
  if s.ask == nil then s.ask = true end
  return s
end

function Share.SetAsk(on)
  local s = Share.State()
  if s then s.ask = on and true or false end
end

local function countsLine(facts)
  local c, parts = Share.Counts(facts), {}
  local order = { "offer", "area", "taxi", "respawn", "vendor", "trainer", "indoors", "qxp", "handin", "drop", "leg" }
  for _, k in ipairs(order) do
    if c[k] then parts[#parts + 1] = format("%d %s", c[k], k) end
  end
  if #parts == 0 then return "No world facts recorded yet." end
  return concat(parts, ", ") .. "."
end
Share.CountsLine = countsLine

function Share.Payload(facts)
  local s = Share.State()
  return {
    v = 1, licence = Share.LICENCE, addon = tostring(DR.version or ""),
    install = s and s.install or Share.NewInstall(), facts = facts or {},
  }
end

-- The copy window. The test harness's font string has no font file, so nothing is shown and no login
-- event is registered there. A real client's font string names its font.
function Share.CanShow()
  if Share._ui ~= nil then return Share._ui end
  Share._ui = false
  if type(CreateFrame) ~= "function" or type(UIParent) ~= "table" then return false end
  local probe = CreateFrame("Frame", nil, UIParent)
  local fs = probe and probe.CreateFontString and probe:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  local font = fs and fs.GetFont and fs:GetFont()
  if probe and probe.Hide then probe:Hide() end
  Share._ui = type(font) == "string"
  return Share._ui
end

local function button(parent, text, x, fn)
  local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
  b:SetSize(110, 22)
  b:SetPoint("BOTTOM", parent, "BOTTOM", x, 12)
  b:SetText(text)
  b:SetScript("OnClick", fn)
  return b
end

-- The windows' solid background: without one the text lies straight on the world (#1270).
local function backdrop(f)
  if not f.SetBackdrop then return end
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
    edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } })
  f:SetBackdropColor(0.04, 0.04, 0.05, 0.96)
  f:SetBackdropBorderColor(0.5, 0.5, 0.5, 1)
end

local WIDE, PAD, GAP = 520, 16, 10
local SAMPLE_LINES, SAMPLE_H, SAMPLE_CHARS = 3, 40, 600

local function label(f, font, under, gap)
  local fs = f:CreateFontString(nil, "OVERLAY", font)
  if under then fs:SetPoint("TOPLEFT", under, "BOTTOMLEFT", 0, -gap)
  else fs:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -PAD) end
  fs:SetWidth(WIDE - 2 * PAD)
  fs:SetJustifyH("LEFT")
  return fs
end

-- The whole text sits in an edit box nobody sees; the window draws only the start of it. An addon may not write to
-- the clipboard, so Copy selects all of the text and the player presses Ctrl+C.
local function selectAll(f)
  f.edit:SetFocus()
  f.edit:HighlightText()
  f.hint:SetText("|cffffd100All of it is selected: press Ctrl+C.|r")
end

local function hiddenBox(f)
  local eb = CreateFrame("EditBox", nil, f)
  eb:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, PAD)
  eb:SetSize(10, 10)
  eb:SetAlpha(0)
  eb:EnableMouse(false)
  eb:SetAutoFocus(false)
  eb:SetFontObject("GameFontHighlightSmall")
  if eb.SetMaxLetters then eb:SetMaxLetters(0) end
  if eb.SetMaxBytes then eb:SetMaxBytes(0) end
  eb:SetScript("OnEscapePressed", function() f:Hide() end)
  eb:SetScript("OnTextChanged", function(self, user)   -- read only
    if user then self:SetText(f.whole); self:HighlightText() end
  end)
  eb:SetScript("OnKeyDown", function(_, key)
    if key == "C" and IsControlKeyDown() then f.hint:SetText("|cff40ff40Copied, all of it.|r Now paste it with Ctrl+V.") end
  end)
  eb:SetScript("OnEditFocusLost", function() f.hint:SetText("Press Copy to select all of it again.") end)
  return eb
end

local function textWindow()
  local f = CreateFrame("Frame", "DingRushShareText", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
  f:SetSize(WIDE, 260)
  f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
  f:SetFrameStrata("DIALOG")
  f:SetToplevel(true)
  f:EnableMouse(true)
  f:SetClampedToScreen(true)
  backdrop(f)
  f.title = label(f, "GameFontNormalLarge")
  f.note = label(f, "GameFontHighlightSmall", f.title, GAP)
  f.sample = label(f, "GameFontDisableSmall", f.note, GAP + 6)
  f.sample:SetHeight(SAMPLE_H)
  if f.sample.SetJustifyV then f.sample:SetJustifyV("TOP") end
  if f.sample.SetNonSpaceWrap then f.sample:SetNonSpaceWrap(true) end
  if f.sample.SetMaxLines then f.sample:SetMaxLines(SAMPLE_LINES) end
  local bg = f:CreateTexture(nil, "ARTWORK")
  bg:SetPoint("TOPLEFT", f.sample, "TOPLEFT", -6, 6)
  bg:SetPoint("BOTTOMRIGHT", f.sample, "BOTTOMRIGHT", 6, -6)
  bg:SetColorTexture(1, 1, 1, 0.06)
  f.hint = label(f, "GameFontHighlightSmall", f.sample, GAP + 6)
  f.edit = hiddenBox(f)
  f.copy = button(f, "Copy", -60, function() selectAll(f) end)
  f.close = button(f, "Close", 60, function() f:Hide() end)
  f:SetScript("OnHide", function() f.edit:ClearFocus() end)
  f:Hide()
  if type(UISpecialFrames) == "table" then UISpecialFrames[#UISpecialFrames + 1] = "DingRushShareText" end
  return f
end

-- The copy window: note (what is in the text), the first lines of the text, Copy and Close.
function Share.ShowText(parts, note, title)
  if not Share.CanShow() then say("The share text needs the game window.") return end
  local f = Share.textFrame or textWindow()
  Share.textFrame = f
  f.whole = concat(parts, " ")   -- the readers take the parts of a text with spaces between them
  f.title:SetText(title or "World facts")
  f.note:SetText(note or "")
  f.sample:SetText(f.whole:sub(1, SAMPLE_CHARS))
  f.edit:SetMultiLine(f.whole:find("\n", 1, true) ~= nil)   -- one line where it can: a long multi-line text stalls the client
  f.edit:SetText(f.whole)
  local function high(fs, least) return fs.GetStringHeight and tonumber(fs:GetStringHeight()) or least end
  f:SetHeight(PAD + high(f.title, 16) + GAP + high(f.note, 60) + GAP + 6 + SAMPLE_H + GAP + 6 + 12 + GAP + 22 + 12)
  f:Show()
  selectAll(f)
end

-- Build the string. The player's click is the act; this does not send.
function Share.Upload()
  if not (DR.Text and DR.Text.Pack) then say("No share text: the text library is not loaded.") return end
  local facts = Share.FromLog(DingRushLog)
  if #facts == 0 then say("No world facts recorded yet.") return end
  local payload = Share.Payload(facts)
  local parts, err = DR.Text.Pack("DRW1", payload)
  if not parts then say("The share text could not be built (" .. tostring(err) .. ").") return end
  local lines = {}
  for i = 1, math.min(4, #facts) do lines[i] = "  " .. Share.Line(facts[i]) end
  if #facts > #lines then lines[#lines + 1] = format("  ... and %d more", #facts - #lines) end
  local note = "Nothing has been sent. You paste it yourself; it is public domain (CC0).\n\n" .. countsLine(facts)
    .. " Install " .. payload.install .. ".\n" .. concat(lines, "\n")
  local s = Share.State()
  if s then
    s.seen = Share.Tally(DingRushLog)
    s.prompted = now()
    s.later = nil
  end
  say(countsLine(facts) .. " Copy the text. It is not sent.")
  Share.ShowText(parts, note)
end

function Share.Later()
  local s = Share.State()
  if not s then return end
  s.later = now() + (Share.K.later or 259200)
  s.prompted = now()
  say("Asked again in a few days. /dr share builds the text whenever you want.")
end

function Share.ShowPrompt(n)
  if not Share.CanShow() or Share.up then return end
  local f = Share.promptFrame
  if not f then
    f = CreateFrame("Frame", "DingRushSharePrompt", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    f:SetSize(460, 220)
    f:SetPoint("TOP", UIParent, "TOP", 0, -140)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    backdrop(f)
    f.done = true
    f:Hide()
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.text:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -16)
    f.text:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -16)
    f.text:SetJustifyH("LEFT")
    local function finish(choice)
      if f.done then return end
      f.done = true
      Share.up = nil
      f:Hide()
      if choice == "upload" then Share.Upload()
      elseif choice == "never" then Share.SetAsk(false); say("DingRush will not ask again. /dr share on turns it back on.")
      else Share.Later() end
    end
    button(f, "Upload", -120, function() finish("upload") end)
    button(f, "Later", 0, function() finish("later") end)
    button(f, "Never", 120, function() finish("never") end)
    f:SetScript("OnHide", function() finish("later") end)
    if type(UISpecialFrames) == "table" then UISpecialFrames[#UISpecialFrames + 1] = "DingRushSharePrompt" end
    Share.promptFrame = f
  end
  f.done = nil
  f.text:SetText(PROMPT .. "\n\n" .. tostring(n or 0) .. " recorded world facts are ready to copy.")
  local h = f.text.GetStringHeight and tonumber(f.text:GetStringHeight()) or 120
  f:SetHeight(math.max(180, (h or 120) + 70))
  Share.up = true
  f:Show()
end

function Share.MaybePrompt()
  if Share.up or not Share.CanShow() then return end
  if inCombat() then Share.deferred = true return end
  if type(DingRushDB) ~= "table" then return end
  local s = type(DingRushDB.share) == "table" and DingRushDB.share or nil
  if s and s.ask == false then return end
  local t = now()
  if s and s.later and t < s.later then return end
  if s and not (s.later) and s.prompted and t - s.prompted < (Share.K.every or 604800) then return end
  local seen = s and tonumber(s.seen) or 0
  local n = Share.Tally(DingRushLog, seen + (Share.K.minFacts or 15))
  if n - seen < (Share.K.minFacts or 15) then return end
  Share.ShowPrompt(n - seen)
end

local armed
local function arm()
  if armed or not (C_Timer and C_Timer.After) then return end
  armed = true
  C_Timer.After(90, function()
    armed = nil
    Share.MaybePrompt()
  end)
end

if DR.On and Share.CanShow() then
  DR:On("PLAYER_ENTERING_WORLD", arm)
  DR:On("PLAYER_REGEN_ENABLED", function()
    if Share.deferred then Share.deferred = nil; arm() end
  end)
end

DR.commands = DR.commands or {}
DR.commands.share = function(rest)
  local w = (tostring(rest or ""):match("^%s*(%S*)") or ""):lower()
  if w == "off" or w == "never" then Share.SetAsk(false); say("DingRush will not ask to share. /dr share still builds the text.") return end
  if w == "on" then Share.SetAsk(true); say("DingRush will ask from time to time.") return end
  if w == "id" then
    local st = Share.State()
    say(st and ("Your share install id: " .. st.install .. " . It deletes your shared facts at /delete-my-data. Keep it private.") or "No install id yet: log in first.")
    return
  end
  if w == "preview" then
    local facts = Share.FromLog(DingRushLog)
    say(countsLine(facts))
    for i = 1, math.min(8, #facts) do say("  " .. Share.Line(facts[i])) end
    return
  end
  if w ~= "" then say("usage: /dr share [on | off | preview | id]") return end
  Share.Upload()
end

if type(DR.COMMAND_HELP) == "table" then
  DR.COMMAND_HELP.share = "[on | off | preview | id] - world facts as a text you copy (CC0); off: never ask; id: your install id (delete-my-data)"
end
if type(DR.COMMAND_ARGS) == "table" then
  DR.COMMAND_ARGS.share = { words = { "on", "off", "never", "preview", "id" }, usage = "on | off | preview | id" }
end
