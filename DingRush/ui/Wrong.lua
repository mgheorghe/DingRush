-- UI, "this is wrong" (#646): a small button on the NOW card's top border; it records the step (DR:WrongClick).
local _, DR = ...
local UI = DR.UI
local W, H = 44, 12 -- the button's size
UI.WRONG_W = W

-- A plain button (no protected call): works in combat.
function UI:CreateWrongButton(f)
  local b = CreateFrame("Button", nil, f)
  b:SetSize(W, H)
  local t = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  t:SetAllPoints(b)
  t:SetText("|cffff6050wrong?|r")
  if b.SetFontString then b:SetFontString(t) end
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
  b:SetScript("OnLeave", DR.Safe("wrong tip", function() if GameTooltip then GameTooltip:Hide() end end))
  b:Hide()
  self.wrongButton = b
end

-- On the NOW card's top border, right end; the card's size does not change.
function UI:PlaceWrong(L)
  local b, c = self.wrongButton, L and L.cards and L.cards.now
  if not b then return end
  b:SetShown(c ~= nil)
  if not c then return end
  b:ClearAllPoints()
  b:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", -14, c.top + 6)
end
