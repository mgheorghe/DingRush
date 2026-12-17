-- Aura-read guards (#851): Forever can make the player's auras secret, and the read itself then throws.
local _, DR = ...

-- #851: true when Forever says the player's auras (index i of filter, when given) are secret: reading them would throw
function DR.U.aurasSecret(i, filter)
  local S = C_Secrets
  if type(S) ~= "table" then return false end
  if type(S.ShouldAurasBeSecret) == "function" then
    local ok, v = pcall(S.ShouldAurasBeSecret)
    if ok and v == true then return true end
  end
  if i and type(S.ShouldUnitAuraIndexBeSecret) == "function" then
    local ok, v = pcall(S.ShouldUnitAuraIndexBeSecret, "player", i, filter or "HELPFUL")
    if ok and v == true then return true end
  end
  return false
end
-- #851: an aura read that threw the expected "secret" error (no debug line for it)
function DR.U.secretErr(err) return tostring(err):find("secret", 1, true) ~= nil end
