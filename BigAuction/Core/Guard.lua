-- BIG AUCTION - overpay guard: when buying through Blizzard's own auction
-- house window, warn before paying far more than an item is worth.
--
-- The guard only watches: it hooks the auction frame's buy methods after
-- they ran (hooksecurefunc) and shows its own warning next to the dialog. It
-- never touches Blizzard's frames or blocks the purchase.
local _, ns = ...

local L = ns.L
local Util, DB = ns.Util, ns.DB
local Guard = {}
ns.Guard = Guard

-- The reference for "worth": the history price, else the market value of the
-- last full scan.
function Guard.Worth(key)
  local rec = DB:Get(key)
  if not rec then return nil end
  return DB:Reference(rec) or rec.mv
end

-- ratio of price to worth when it crosses the warning threshold, else nil
function Guard.Check(unitPrice, worth, threshold)
  if not unitPrice or unitPrice <= 0 or not worth or worth <= 0 then return nil end
  local ratio = unitPrice / worth
  if ratio * 100 >= threshold then return ratio end
  return nil
end

local function warn(key, itemID, link, unitPrice, quantity)
  local settings = ns.settings
  if not settings.overpayWarn then return end
  local worth = Guard.Worth(key)
  local ratio = Guard.Check(unitPrice, worth, settings.overpayRatio)
  if not ratio then return end
  link = link or select(2, Util.ItemInfo(itemID)) or ("#" .. itemID)
  local name = Util.NameFromLink(link) or link
  ns:Print(L.GUARD_CHAT, link, Util.Money(unitPrice, true), Util.Money(worth, true), ratio)
  ns:Fire("ALERT", {
    kind = "guard",
    itemID = itemID,
    title = L.GUARD_TITLE,
    text = L.GUARD_TEXT:format(name, ratio, Util.MoneyPlain(worth)),
    sound = "RAID_WARNING",
    danger = true,
    anchor = "auctionhouse",
    duration = 12,
  })
end

local function itemBuy(_, auctionID, price)
  local ok, info = pcall(C_AuctionHouse.GetAuctionInfoByID, auctionID)
  if not ok or not info or not info.itemKey then return end
  local itemID = info.itemKey.itemID
  local key = itemID
  if info.itemLink and Util.IsGear(itemID) then key = Util.KeyFromLink(info.itemLink, itemID) end
  warn(key, itemID, info.itemLink, price, 1)
end

local function commodityBuy(_, itemID, quantity, unitPrice)
  if not itemID then return end
  warn(itemID, itemID, nil, unitPrice, quantity)
end

local hooked = false
ns:Listen("AH_OPENED", function()
  if hooked or not AuctionHouseFrame or not hooksecurefunc then return end
  hooked = true
  local frame = AuctionHouseFrame
  local function hook(method, fn)
    if type(frame[method]) == "function" then
      hooksecurefunc(frame, method, function(...) pcall(fn, ...) end)
    end
  end
  hook("StartItemBuyout", itemBuy)
  hook("StartItemBid", itemBuy)
  hook("StartCommoditiesPurchase", commodityBuy)
end)
