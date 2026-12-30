-- UI: the right-click menu of a quest row (#1397): "Focus this quest" first, then the Here row's actions.
local _, DR = ...
local UI = DR.UI
local ipairs, tonumber, type = ipairs, tonumber, type

-- The menu's first entry for quest q; kind: the step it is held for (nil: its objectives).
function UI.FocusEntry(q, kind)
  local F = DR.QuestFocus
  if F.Q() == q then return { key = "unfocus", text = "Release the focus", func = F.Release } end
  return { key = "focus", text = "Focus this quest", func = function() F.Set(q, kind) end }
end

-- The quest step a NEXT row shows now ({type, q, name}), else nil: a row whose text was replaced since is none.
function UI:RowStep(key)
  local rows = self.last
  local s = rows and type(rows.stepOf) == "table" and rows.stepOf[key]
  if not (type(s) == "table" and s.q and rows[key] == s.text) then return nil end
  return s
end

function UI.NoteStep(rows, key, s, kind)
  rows.stepOf = rows.stepOf or {}
  local q = type(s) == "table" and tonumber(s.q)
  rows.stepOf[key] = q and { q = q, type = kind or s.type, name = s.name, text = rows[key] } or nil
end

function UI.StepMenuEntries(s)
  local N = DR.Nav
  local name = s.name or N.QuestName(s.q)
  if UI.QuestLogIndex(s.q) then return UI.HereMenuEntries({ q = s.q, quest = { title = name } }, s.type) end
  return { { title = true, text = name }, UI.FocusEntry(s.q, s.type) }
end

function UI:StepRowMenu(key, owner)
  local s = self:RowStep(key)
  if not s then return nil end
  if DR.RecUI then DR:RecUI("next-menu", s.q) end
  return self:ShowMenu(owner or self.frame, UI.StepMenuEntries(s))
end
