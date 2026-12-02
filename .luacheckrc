-- luacheck configuration: run `luacheck BigAuction` from the repository root.
std = "lua51"
max_line_length = 160
self = false
unused_args = false

-- translated sentences are as long as they are
files["BigAuction/Locales.lua"] = { max_line_length = false }
-- generated data
files["BigAuction/Data/Recipes.lua"] = { max_line_length = false }

-- globals the addon defines
globals = {
  "BigAuction", "BigAuctionDB", "SlashCmdList",
  "SLASH_BIGAUCTION1", "SLASH_BIGAUCTION2", "SLASH_BIGAUCTION3",
  "BigAuction_OnAddonCompartmentClick", "BigAuction_OnAddonCompartmentEnter", "BigAuction_OnAddonCompartmentLeave",
}

-- globals of the WoW Forever client the addon reads
read_globals = {
  "C_AddOns", "C_AuctionHouse", "C_CVar", "C_Container", "C_GameRules", "C_Item", "C_Timer", "C_TooltipInfo",
  "Enum", "CreateFrame", "UIParent", "GameTooltip", "ItemRefTooltip", "Minimap", "MerchantFrame", "AuctionHouseFrame",
  "GameFontNormal", "ChatFontNormal", "STANDARD_TEXT_FONT", "DEFAULT_CHAT_FRAME", "UISpecialFrames", "ITEM_QUALITY_COLORS",
  "SOUNDKIT", "PlaySound", "TooltipDataProcessor", "TooltipUtil", "ItemLocation", "HandleModifiedItemClick",
  "NUM_BAG_SLOTS", "NUM_TOTAL_EQUIPPED_BAG_SLOTS",
  "GetTime", "GetServerTime", "GetMoney", "GetLocale", "GetCursorPosition", "GetRealmName", "GetNormalizedRealmName",
  "GetCurrentRegionName", "UnitFactionGroup", "IsShiftKeyDown", "IsControlKeyDown", "debugprofilestop", "geterrorhandler",
  "tinsert",
  -- added with the market, crafting, auctions, mail and farming features
  "C_TradeSkillUI", "C_MerchantFrame", "C_Map", "C_Mail", "UnitFullName", "UnitName", "UnitGUID", "Ambiguate",
  "GetMerchantNumItems", "GetMerchantItemID", "hooksecurefunc", "MailFrame",
  "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "HasInboxItem", "TakeInboxItem", "TakeInboxMoney",
  -- where recipes are taught: trainers and merchants
  "C_Trainer", "GetNumTrainerServices", "GetTrainerServiceInfo", "GetTrainerServiceCost", "GetTrainerServiceSkillReq",
  "GetTrainerServiceStepIndex", "GetTrainerServiceTypeFilter", "IsTradeskillTrainer", "GetZoneText", "GetSubZoneText",
  "C_Reputation",
}
