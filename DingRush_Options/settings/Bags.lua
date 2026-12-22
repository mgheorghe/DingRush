-- DingRush settings, part 8: the Bags and alts page (Esc > Options > AddOns > DingRush > Bags and alts, /dr settings bags).
local DR = DingRush
local S = DR.Settings

S.AddPage({ id = "bags", name = "Bags and alts", area = "bags", rows = {
  { head = "Vendor" },
  { key = "autoSellJunk", label = "Sell grey items at a vendor" },
  { key = "autoRepair", label = "Repair at a vendor" },
  { key = "townSupplyLevel", label = "Food and drink errands from level" },
  { key = "soulShardKeep", label = "Soul Shards to keep (warlock)" },
  { head = "Alts and mail" },
  { key = "bankAlt", label = "Bank alt (this account's characters here)" },
  { key = "mailCloth", label = "Mail cloth to an alt with Tailoring" },
  { key = "mailGreens", label = "Mail BoE gear to an alt with Enchanting" },
  { key = "mailRecipes", label = "Mail recipes to an alt" },
  { key = "mailOwn", label = "Use DingRush's mail send even with TSM" },
} })
