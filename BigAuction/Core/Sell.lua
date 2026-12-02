-- BIG AUCTION - reselling what was bought: bag lookup, price suggestion,
-- posting to the auction house and selling vendor deals to a merchant.
local _, ns = ...

local L = ns.L
local Util, DB, AH = ns.Util, ns.DB, ns.AH

local Sell = { live = {} } -- live[key text] = { min = lowest competing price, time }
ns.Sell = Sell

local floor, ceil, min, max = math.floor, math.ceil, math.min, math.max
local GetTime = GetTime

local LIVE_MAX_AGE = 120 -- seconds a live price stays trusted

----------------------------------------------------------------------------
-- bags

local function bagRange()
  local last = NUM_TOTAL_EQUIPPED_BAG_SLOTS or NUM_BAG_SLOTS or 4
  return 0, last
end

local function slotKey(info)
  local itemID = info.itemID
  if Util.IsGear(itemID) then return Util.KeyFromLink(info.hyperlink, itemID) end
  return itemID
end

-- price key -> { count, bag, slot } of everything in the bags that is not soulbound
function Sell:Bags()
  local found = {}
  local first, last = bagRange()
  for bag = first, last do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not info.isBound then
        local key = tostring(slotKey(info))
        local entry = found[key]
        if not entry then
          entry = { count = 0, bag = bag, slot = slot }
          found[key] = entry
        end
        entry.count = entry.count + (info.stackCount or 1)
      end
    end
  end
  return found
end

----------------------------------------------------------------------------
-- price suggestion

-- What to list an inventory entry for.
-- returns price per unit, break-even price, source ("live" | "scan" | "target")
function Sell:Suggest(entry)
  local settings = ns.settings
  local keep = 1 - DB:Cut()
  local breakEven = entry.qty > 0 and ceil(entry.cost / entry.qty / keep) or 0
  local rec = DB:Get(entry.key)
  local ref = DB:Reference(rec)
  local live = self.live[tostring(entry.key)]
  local price, source
  if live and GetTime() - live.time < LIVE_MAX_AGE then
    source = "live"
    if live.min then
      price = live.min - settings.undercut
      if ref and ref < price then price = ref end
    else
      -- nobody else sells it right now: ask for what it is worth
      price = ref or entry.sell
    end
  elseif rec and rec.mn and (rec.q or 0) > 0 then
    source = "scan"
    price = rec.mn - settings.undercut
    if ref and ref < price then price = ref end
  else
    source = "target"
    price = ref or entry.sell
  end
  if not price or price <= 0 then price = entry.sell or breakEven end
  if C_AuctionHouse.SupportsCopperValues and not C_AuctionHouse.SupportsCopperValues() then
    price = max(100, floor(price / 100) * 100)
  end
  return floor(price), breakEven, source
end

-- Look up the cheapest competing auction of an inventory entry.
function Sell:Refresh(entry, callback)
  if not AH.open then return end
  local id = tostring(entry.key)
  local fake = { key = entry.key, itemID = entry.itemID, link = entry.link }
  -- reuse the deal machinery to find the right auction house key
  local itemKey = ns.Deals.itemKeys[entry.key]
  if not itemKey then
    local rec = DB:Get(entry.key)
    if Util.IsGear(entry.itemID) and not (rec and rec.il) then
      -- gear nobody scanned in this session: the scan price has to do
      if callback then callback(false) end
      return
    end
    itemKey = C_AuctionHouse.MakeItemKey(entry.itemID, rec and rec.il or 0, 0, 0)
  end
  AH:Search(itemKey, function(result)
    if not result then
      if callback then callback(false) end
      return
    end
    local lowest
    local variant = Util.IsVariantKey(fake.key)
    for i = 1, #result.rows do
      local row = result.rows[i]
      if not row.own and (not variant or Util.KeyFromLink(row.link, fake.itemID) == fake.key) then
        lowest = row.p
        break
      end
    end
    self.live[id] = { min = lowest, time = GetTime(), commodity = result.commodity }
    ns:Fire("SELL_UPDATED")
    if callback then callback(true) end
  end, "sell")
end

function Sell:RefreshAll()
  if not AH.open then return end
  AH:CancelTag("sell")
  local bags = self:Bags()
  for _, entry in pairs(ns.Ledger:Inventory()) do
    if entry.kind ~= "vendor" and bags[tostring(entry.key)] then self:Refresh(entry) end
  end
end

----------------------------------------------------------------------------
-- posting (call from a click handler only)

local function location(slot)
  return ItemLocation:CreateFromBagAndSlot(slot.bag, slot.slot)
end

-- returns true when the auction was requested, or false and a reason
function Sell:Post(entry, price)
  if not AH.open then return false, L.MSG_NEED_AH end
  if self.pendingPost then return false, L.SELL_WAIT end
  if not C_AuctionHouse.IsThrottledMessageSystemReady() then return false, L.SELL_WAIT end
  local slot = self:Bags()[tostring(entry.key)]
  if not slot then return false, L.SELL_NOT_IN_BAGS end
  local item = location(slot)
  if not C_AuctionHouse.IsSellItemValid(item, false) then return false, L.SELL_INVALID end

  local duration = ns.settings.postDuration
  local available = C_AuctionHouse.GetAvailablePostCount(item) or slot.count
  local quantity = max(1, min(entry.qty, available))
  local status = C_AuctionHouse.GetItemCommodityStatus(item)
  local commodity = status == Enum.ItemCommodityStatus.Commodity

  local deposit
  if commodity then
    deposit = C_AuctionHouse.CalculateCommodityDeposit(entry.itemID, duration, quantity)
  else
    deposit = C_AuctionHouse.CalculateItemDeposit(item, duration, quantity)
  end
  if deposit and GetMoney() < deposit then return false, L.SELL_NO_DEPOSIT end

  local pending = {
    key = entry.key, quantity = quantity, unit = price, commodity = commodity,
    args = commodity and { item, duration, quantity, price } or { item, duration, quantity, nil, price },
    time = GetTime(),
  }
  self.pendingPost = pending
  local needsConfirmation
  if commodity then
    needsConfirmation = C_AuctionHouse.PostCommodity(item, duration, quantity, price)
  else
    needsConfirmation = C_AuctionHouse.PostItem(item, duration, quantity, nil, price)
  end
  pending.needsConfirmation = needsConfirmation and true or false
  C_Timer.After(10, function()
    if Sell.pendingPost == pending then
      Sell.pendingPost = nil
      ns:Fire("SELL_UPDATED")
    end
  end)
  ns:Fire("SELL_UPDATED")
  return true
end

-- The game asked for a confirmation (e.g. priced below what a vendor pays).
function Sell:ConfirmPost()
  local pending = self.pendingPost
  if not (pending and pending.needsConfirmation) then return false end
  pending.needsConfirmation = false
  local a = pending.args
  if pending.commodity then
    C_AuctionHouse.ConfirmPostCommodity(a[1], a[2], a[3], a[4])
  else
    C_AuctionHouse.ConfirmPostItem(a[1], a[2], a[3], a[4], a[5])
  end
  return true
end

ns:On("AUCTION_HOUSE_AUCTION_CREATED", function(auctionID)
  local pending = Sell.pendingPost
  if not pending then return end
  Sell.pendingPost = nil
  ns.Ledger:TrackPost(auctionID, pending.key, pending.quantity, pending.unit)
  Sell.live[tostring(pending.key)] = nil
  ns:Print(L.SELL_POSTED, Util.Comma(pending.quantity), Util.Money(pending.unit, true))
  ns:Fire("SELL_UPDATED")
end)

ns:On("AUCTION_HOUSE_POST_ERROR", function()
  if not Sell.pendingPost then return end
  Sell.pendingPost = nil
  ns:Fire("SELL_UPDATED")
end)

ns:Listen("AH_CLOSED", function()
  Sell.pendingPost = nil
  Sell.live = {}
end)

----------------------------------------------------------------------------
-- vendor deals: sell them to a merchant

Sell.merchantOpen = false

ns:On("MERCHANT_SHOW", function()
  Sell.merchantOpen = true
  ns:Fire("MERCHANT_STATE")
end)

ns:On("MERCHANT_CLOSED", function()
  Sell.merchantOpen = false
  Sell.vendoring = false
  ns:Fire("MERCHANT_STATE")
end)

-- inventory entries bought to be vendored that are in the bags right now
function Sell:VendorList()
  local list = {}
  local bags = self:Bags()
  for _, entry in pairs(ns.Ledger:Inventory()) do
    if entry.kind == "vendor" and bags[tostring(entry.key)] then list[#list + 1] = entry end
  end
  return list
end

-- Sell every bought vendor deal, one bag slot at a time.
function Sell:VendorAll()
  if not self.merchantOpen or self.vendoring then return end
  local wanted = {}
  for _, entry in ipairs(self:VendorList()) do wanted[tostring(entry.key)] = entry end
  local slots = {}
  local first, last = bagRange()
  for bag = first, last do
    for slot = 1, C_Container.GetContainerNumSlots(bag) or 0 do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not info.isBound and not info.isLocked then
        local entry = wanted[tostring(slotKey(info))]
        if entry then slots[#slots + 1] = { bag = bag, slot = slot, entry = entry, count = info.stackCount or 1 } end
      end
    end
  end
  if #slots == 0 then return end
  self.vendoring = true
  local index, sold = 0, 0
  local function step()
    if not Sell.merchantOpen or not Sell.vendoring then
      Sell.vendoring = false
      return
    end
    index = index + 1
    local s = slots[index]
    if not s then
      Sell.vendoring = false
      if sold > 0 then ns:Print(L.SELL_VENDORED, Util.Money(sold, true)) end
      ns:Fire("MERCHANT_STATE")
      return
    end
    local entry = s.entry
    local price = DB:VendorPrice(entry.itemID)
    -- never sell more than was bought for vendoring
    if price and entry.qty >= s.count then
      C_Container.UseContainerItem(s.bag, s.slot)
      C_Timer.After(0.35, function()
        -- booked only once the merchant really took it
        local now = C_Container.GetContainerItemInfo(s.bag, s.slot)
        if not now or now.itemID ~= entry.itemID then
          ns.Ledger:AddSale(entry.key, s.count, price * s.count, "vendor")
          sold = sold + price * s.count
        end
        step()
      end)
    else
      step()
    end
  end
  step()
end
