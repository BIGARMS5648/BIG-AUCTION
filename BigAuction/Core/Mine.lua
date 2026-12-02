-- BIG AUCTION - our own auctions: are they still the cheapest, or did someone
-- undercut them?
--
-- The owned list comes from C_AuctionHouse.QueryOwnedAuctions (asked on every
-- visit). The competition comes from a live search per item (Mine:CheckAll,
-- searching with our auctions kept apart) and from every quick scan, whose
-- lowest price per item tells at once when someone went below us.
local _, ns = ...

local L = ns.L
local Util, AH = ns.Util, ns.AH
local Mine = {
  auctions = {}, -- normalized owned auctions
  competitor = {}, -- key text -> { price = lowest price of someone else, time, source }
  alerted = {}, -- key text -> price already alerted
}
ns.Mine = Mine

local floor = math.floor
local GetTime = GetTime

local SOLD = (Enum.AuctionStatus and Enum.AuctionStatus.Sold) or 1
local FRESH = 30 * 60 -- seconds a competitor price stays trusted

local function keyOf(itemKey, link)
  local itemID = itemKey and itemKey.itemID
  if not itemID then return nil end
  if link and Util.IsGear(itemID) then return Util.KeyFromLink(link, itemID) end
  return itemID
end

local function isCommodity(itemKey)
  local ok, info = pcall(C_AuctionHouse.GetItemKeyInfo, itemKey)
  if ok and info then return info.isCommodity and true or false end
  return nil
end

----------------------------------------------------------------------------
-- reading the owned list

local function read()
  local owned = C_AuctionHouse.GetOwnedAuctions()
  if type(owned) ~= "table" then return end
  local list = {}
  for i = 1, #owned do
    local a = owned[i]
    local key = keyOf(a.itemKey, a.itemLink)
    if key and a.auctionID then
      local quantity = (a.quantity and a.quantity > 0) and a.quantity or 1
      local commodity = isCommodity(a.itemKey)
      if commodity == nil then commodity = quantity > 1 end
      local buyout = a.buyoutAmount or 0
      -- commodities show the unit price, other auctions the price of the lot
      local unit = commodity and buyout or floor(buyout / quantity)
      list[#list + 1] = {
        id = a.auctionID,
        itemKey = a.itemKey,
        itemID = a.itemKey.itemID,
        key = key,
        link = a.itemLink,
        sold = a.status == SOLD,
        quantity = quantity,
        unit = unit,
        bid = a.bidAmount,
        timeLeft = a.timeLeftSeconds,
        commodity = commodity,
      }
    end
  end
  Mine.auctions = list
  Mine.readAt = GetTime()
  Mine:Evaluate()
end

-- our lowest unit price per item ID, over the active auctions
function Mine:OwnMinimum()
  local byItem = {}
  for _, a in ipairs(self.auctions) do
    if not a.sold and a.unit > 0 and (not byItem[a.itemID] or a.unit < byItem[a.itemID]) then
      byItem[a.itemID] = a.unit
    end
  end
  return byItem
end

-- status of every auction against the freshest competitor price we have
function Mine:Evaluate()
  local now = GetTime()
  local undercut = 0
  for _, a in ipairs(self.auctions) do
    local known = self.competitor[tostring(a.key)]
    if known and now - known.time > FRESH then known = nil end
    -- math.huge: nobody else sells it
    a.alone = known ~= nil and known.price == math.huge
    a.competitor = (known and not a.alone) and known.price or nil
    if a.sold then
      a.status = "sold"
    elseif a.alone then
      a.status = "lowest"
    elseif not a.competitor then
      a.status = "unknown"
    elseif a.competitor < a.unit then
      a.status = "undercut"
      undercut = undercut + 1
    elseif a.competitor == a.unit then
      a.status = "tied"
    else
      a.status = "lowest"
    end
    a.suggest = a.competitor and math.max(1, a.competitor - ns.settings.undercut) or nil
  end
  self.undercutCount = undercut
  ns:Fire("MINE_UPDATED")
end

function Mine:Query()
  if not AH.open then return end
  if ns.Scan:IsRunning() or AH:IsBusy() or not C_AuctionHouse.IsThrottledMessageSystemReady() then
    if not self.queryPending then
      self.queryPending = true
      C_Timer.After(2, function()
        self.queryPending = false
        self:Query()
      end)
    end
    return
  end
  C_AuctionHouse.QueryOwnedAuctions({})
end

ns:On("OWNED_AUCTIONS_UPDATED", read)
ns:On("AUCTION_CANCELED", function() Mine:Query() end)
ns:On("AUCTION_HOUSE_AUCTION_CREATED", function() C_Timer.After(1, function() Mine:Query() end) end)

----------------------------------------------------------------------------
-- competition

local function alert(a, price)
  local id = tostring(a.key)
  if Mine.alerted[id] and price >= Mine.alerted[id] then return end
  Mine.alerted[id] = price
  if not ns.settings.undercutAlerts then return end
  local link = a.link or select(2, Util.ItemInfo(a.itemID)) or ("#" .. a.itemID)
  ns:Print(L.UNDERCUT_CHAT, link, Util.Money(price, true), Util.Money(a.unit, true))
  ns:Fire("ALERT", {
    kind = "undercut",
    itemID = a.itemID,
    title = L.UNDERCUT_TITLE,
    text = L.UNDERCUT_TEXT:format(Util.NameFromLink(link) or link, Util.MoneyPlain(price)),
    sound = "UI_RAID_BOSS_WHISPER_WARNING",
    page = "mine",
  })
end

local function note(key, price, source)
  Mine.competitor[tostring(key)] = { price = price, time = GetTime(), source = source }
end

-- A quick scan saw this item's lowest price (ours included). Below our own
-- lowest price means someone else undercut us.
function Mine:CheckBrowse(itemID, minPrice)
  if not minPrice or #self.auctions == 0 then return end
  local own = self.ownMin and self.ownMin[itemID]
  if not own then return end
  if minPrice < own then
    note(itemID, minPrice, "browse")
    for _, a in ipairs(self.auctions) do
      if a.itemID == itemID and not a.sold and a.key == itemID and a.unit > minPrice then
        alert(a, minPrice)
        break
      end
    end
  end
end

-- after the quick scan has run through every item
function Mine:AfterBrowse()
  self:Evaluate()
end

-- Live search of every item we have listed, with our auctions kept apart.
function Mine:CheckAll()
  if not AH.open then return end
  AH:CancelTag("mine")
  local seen = {}
  for _, a in ipairs(self.auctions) do
    local id = tostring(a.key)
    if not a.sold and not seen[id] then
      seen[id] = true
      local variant = Util.IsVariantKey(a.key)
      AH:Search(a.itemKey, function(result)
        if not result then return end
        local lowest
        for _, row in ipairs(result.rows) do
          local mine = row.own
          -- a commodity row holds everybody's units at that price
          if mine and row.ownQty and row.q > row.ownQty then mine = false end
          if not mine and (not variant or Util.KeyFromLink(row.link, a.itemID) == a.key) then
            lowest = row.p
            break
          end
        end
        if lowest then
          note(a.key, lowest, "search")
        else
          -- nobody else sells it: we are the cheapest by definition
          note(a.key, math.huge, "search")
        end
        Mine:Evaluate()
        for _, other in ipairs(Mine.auctions) do
          if tostring(other.key) == id and other.status == "undercut" then
            alert(other, lowest)
            break
          end
        end
      end, "mine", false, true)
    end
  end
end

-- Cancel one of our auctions (call from a click handler only). The item comes
-- back by mail.
function Mine:Cancel(a)
  if not AH.open or a.sold then return false end
  if not C_AuctionHouse.CanCancelAuction(a.id) then return false end
  C_AuctionHouse.CancelAuction(a.id)
  return true
end

function Mine:CancelCost(a)
  local ok, cost = pcall(C_AuctionHouse.GetCancelCost, a.id)
  if ok then return cost end
  return nil
end

----------------------------------------------------------------------------

ns:Listen("MINE_UPDATED", function()
  Mine.ownMin = Mine:OwnMinimum()
end)

ns:Listen("AH_OPENED", function()
  Mine.competitor = {}
  C_Timer.After(2, function() Mine:Query() end)
end)

ns:Listen("AH_CLOSED", function()
  -- the competition moves on while we are away
  Mine.competitor = {}
  for _, a in ipairs(Mine.auctions) do
    a.status = a.sold and "sold" or "unknown"
    a.competitor = nil
  end
  ns:Fire("MINE_UPDATED")
end)
