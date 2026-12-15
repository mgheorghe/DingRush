-- UI, "this is wrong" (#646): an icon in the hover-only control row on the NOW card's top border; it records the step
-- (DR:WrongClick). #782: no text label, it was drawn over the step arrows.
local _, DR = ...
local UI = DR.UI

-- A plain button (no protected call): works in combat. Placed left of `right` (the back arrow), one of UI.controls.
function UI:CreateWrongButton(f, right)
  local b = CreateFrame("Button", nil, f)
  b:SetSize(16, 16)
  UI.ApplyIcon(b, UI.ICONS.wrong)
  b:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
  b:SetScript("OnClick", DR.Safe("wrong click", function() DR:WrongClick() end))
  b:SetScript("OnEnter", DR.Safe("wrong tip", function(self)
    if GameTooltip then
      GameTooltip:SetOwner(self, "ANCHOR_TOP")
      DR.Tip.Title(GameTooltip, "This step is wrong")
      DR.Tip.Row(GameTooltip, "Click", "notes it and what you do next")
      GameTooltip:Show()
    end
  end))
  b:SetScript("OnLeave", DR.Safe("wrong tip", function()
    if GameTooltip then GameTooltip:Hide() end
    UI:UpdateControls()
  end))
  b:SetPoint("RIGHT", right, "LEFT", -2, 0)
  b:Hide()
  self.controls[#self.controls + 1] = b
  self.wrongButton = b
  return b
end
