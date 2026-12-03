-- BIG AUCTION - confirming deals with a live search and buying them.
--
-- Every purchase is one click of the player: the game only accepts bids from
-- a hardware event, and the addon never tries to work around that.
--   items        one click buys one auction (C_AuctionHouse.PlaceBid)
--   commodities  one click asks for a quote, a second one confirms the total
local _, ns = ...

local L = ns.L
local Util, DB, Deals, AH = ns.Util, ns.DB, ns.Deals, ns.AH

local Buy = {}
ns.Buy = Buy

local min = math.min
local GetTime = GetTime

local MAX_KEY_SEARCHES = 8 -- variants of one item tried before giving up
local AUTO_VERIFY = 10 -- deals confirmed after a scan; the others when selected
local ITEM_TIMEOUT = 8 -- seconds for the server to answer a bid
local QUOTE_TIMEOUT = 25 -- seconds a commodity quote stays open

----------------------------------------------------------------------------
-- which auction house keys to search for a deal

local function makeKey(itemID, itemLevel)
  return C_AuctionHouse.MakeItemKey(itemID, itemLevel or 0, 0, 0)
end

local function resolveKeys(deal, callback, tag, front)
  if deal.live and deal.live.itemKey then
    callback({ deal.live.itemKey })
    return
  end
  local itemID = deal.itemID
  local variant = Util.IsVariantKey(deal.key)

  if not variant then
    local known = Deals.itemKeys[deal.key]
    if known then
      callback({ known })
      return
    end
    if not Util.IsGear(itemID) then
      callback({ makeKey(itemID) })
      return
    end
    local rec = DB:Get(deal.key)
    if rec and rec.il then
      callback({ makeKey(itemID, rec.il) })
      return
    end
  end

  -- gear is listed under keys with its item level (and suffix): take them
  -- from the last quick scan, the matching names first
  local wanted = Util.NameFromLink(deal.link)
  local function order(keys, any)
    local first, rest = {}, {}
    for i = 1, #keys do
      local key = keys[i]
      local isVariant = (key.itemSuffix or 0) ~= 0
      if any or isVariant == variant then
        local info = wanted and C_AuctionHouse.GetItemKeyInfo(key)
        if info and info.itemName == wanted then
          first[#first + 1] = key
        else
          rest[#rest + 1] = key
        end
      end
    end
    for i = 1, #rest do first[#first + 1] = rest[i] end
    return first
  end

  local list = Deals.keysByItem[itemID]
  if list then
    local keys = order(list)
    -- the house keys this item some other way: its keys from the quick scan
    -- still beat a slow search by name
    if #keys == 0 then keys = order(list, true) end
    if #keys > 0 then
      callback(keys)
      return
    end
  end

  -- not seen by a quick scan: ask the auction house by name, as its own UI does
  local name = wanted or Util.ItemInfo(itemID)
  if not name then
    callback({ makeKey(itemID) })
    return
  end
  AH:Browse(name, function(results)
    local found = {}
    if results then
      for i = 1, #results do
        local key = results[i].itemKey
        if key and key.itemID == itemID then found[#found + 1] = key end
      end
    end
    local keys = order(found)
    if #keys == 0 then keys = { makeKey(itemID) } end
    callback(keys)
  end, nil, tag, front)
end

----------------------------------------------------------------------------
-- verification

local announce = Util.Debouncer(0.25, function() ns:Fire("DEALS_UPDATED") end)

local function matches(deal, result)
  if not Util.IsVariantKey(deal.key) then return #result.rows > 0 end
  for i = 1, #result.rows do
    if Util.KeyFromLink(result.rows[i].link, deal.itemID) == deal.key then return true end
  end
  return false
end

-- Search the live listing of a target { key, itemID, link, live } (a deal or
-- an inventory entry): finds the auction house key its auctions are under.
-- callback(result, err), result as AH:Search returns it
function Buy:Lookup(target, callback, tag, front)
  resolveKeys(target, function(keys)
    local index = 0
    local function nextKey()
      index = index + 1
      AH:Search(keys[index], function(result, err)
        if not result then
          callback(nil, err)
          return
        end
        if not matches(target, result) and keys[index + 1] and index < MAX_KEY_SEARCHES then
          nextKey()
          return
        end
        callback(result)
      end, tag, front)
    end
    nextKey()
  end, tag, front)
end

-- callback(stillGood, err)
function Buy:Verify(deal, callback, front)
  if not AH.open then
    if callback then callback(false, "closed") end
    return
  end
  if deal.state == "verifying" then return end
  local previous = deal.state
  deal.state = "verifying"
  ns:Fire("DEAL_CHANGED", deal)

  self:Lookup(deal, function(result, err)
    local ok = false
    if result then
      ok = Deals:ApplyLive(deal, result)
    elseif deal.state == "verifying" then
      deal.state = previous
    end
    ns:Fire("DEAL_CHANGED", deal)
    announce()
    if callback then callback(ok, err) end
  end, "verify", front)
end

-- Confirm the most valuable unconfirmed deals after a scan. The auction house
-- answers one search at a time, so only the top of the list is checked ahead;
-- selecting any other deal checks it first.
-- The first round after opening the auction house reports how long it took.
function Buy:VerifyTop(limit)
  if not ns.settings.autoVerify or not AH.open then return end
  local settings = ns.settings
  local pending = {}
  for i = 1, #Deals.list do
    local deal = Deals.list[i]
    if deal.state == nil and ((deal.kind == "flip" and settings.showFlip) or (deal.kind == "vendor" and settings.showVendor)) then
      pending[#pending + 1] = deal
    end
  end
  if #pending == 0 then return end
  table.sort(pending, function(a, b) return a.profit > b.profit end)
  local count = min(#pending, limit or AUTO_VERIFY)
  local report = not self.reported
  self.reported = true
  local left, complete = count, true
  local started, searches = GetTime(), AH.searches
  local function done(_, err)
    if err == "cancelled" or err == "closed" or err == "scan" then complete = false end
    left = left - 1
    if left > 0 or not report or not complete or not AH.open then return end
    local seconds = GetTime() - started
    local made = AH.searches - searches
    ns:Print(L.MSG_VERIFY_DONE, count, seconds, made > 0 and seconds / made or 0)
  end
  for i = 1, count do self:Verify(pending[i], done) end
end

ns:Listen("SCAN_DONE", function(kind, ok)
  if ok and kind == "quick" then Buy:VerifyTop() end
end)

ns:Listen("AH_OPENED", function()
  Buy.reported = false
end)

----------------------------------------------------------------------------
-- purchase state

-- Buy.pending = { deal, kind = "item" | "commodity", stage, ... } while a purchase is in flight
function Buy:IsBusy()
  return self.pending ~= nil
end

local function notify(text, bad)
  Buy.message, Buy.messageBad, Buy.messageAt = text, bad or false, GetTime()
  ns:Fire("BUY_STATE")
end

local function clear(reverify)
  local pending = Buy.pending
  Buy.pending = nil
  ns:Fire("BUY_STATE")
  if pending and reverify and AH.open then Buy:Verify(pending.deal, nil, true) end
end

-- What the next click on "buy" would purchase: rows, units and cost.
function Buy:Plan(deal)
  local live = deal.live
  if not live or deal.state ~= "verified" then return nil end
  local left = deal.units
  local units, cost, first = 0, 0, nil
  for i = 1, #live.rows do
    if left <= 0 then break end
    local row = live.rows[i]
    if row.p > deal.top then break end
    local take = min(row.q, left)
    first = first or row
    units = units + take
    cost = cost + take * row.p
    left = left - take
  end
  if units == 0 then return nil end
  return { first = first, units = units, cost = cost, commodity = live.commodity }
end

----------------------------------------------------------------------------
-- items: one auction per click

local function buyItem(deal, plan)
  local row = plan.first
  if GetMoney() < row.p then
    notify(L.BUY_NO_MONEY, true)
    return false
  end
  local pending = { deal = deal, kind = "item", auctionID = row.id, price = row.p, row = row }
  Buy.pending = pending
  C_AuctionHouse.PlaceBid(row.id, row.p)
  notify(L.BUY_BIDDING)
  C_Timer.After(ITEM_TIMEOUT, function()
    if Buy.pending == pending then
      notify(L.BUY_NO_ANSWER, true)
      clear(true)
    end
  end)
  return true
end

ns:On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(auctionID)
  local pending = Buy.pending
  if not (pending and pending.kind == "item" and pending.auctionID == auctionID) then return end
  local deal = pending.deal
  ns.Ledger:AddPurchase(deal, 1, pending.price)
  -- show the progress right away; the live search that follows sets the truth
  local row = pending.row
  row.q = row.q - 1
  if row.q <= 0 then
    local rows = deal.live and deal.live.rows
    if rows then
      for i = 1, #rows do
        if rows[i] == row then
          table.remove(rows, i)
          break
        end
      end
    end
  end
  deal.units = deal.units - 1
  deal.cost = deal.cost - pending.price
  Util.PlaySound("LOOT_WINDOW_COIN_SOUND")
  notify(L.BUY_DONE:format(1, Util.Money(pending.price, true)))
  clear(true)
end)

----------------------------------------------------------------------------
-- commodities: quote, then confirm

local function buyCommodity(deal, plan)
  if GetMoney() < plan.cost then
    notify(L.BUY_NO_MONEY, true)
    return false
  end
  local pending = {
    deal = deal,
    kind = "commodity",
    stage = "quote",
    itemID = deal.itemID,
    units = plan.units,
    expected = plan.cost,
  }
  Buy.pending = pending
  C_AuctionHouse.StartCommoditiesPurchase(deal.itemID, plan.units)
  notify(L.BUY_QUOTING)
  C_Timer.After(QUOTE_TIMEOUT, function()
    if Buy.pending == pending and pending.stage ~= "buying" then
      C_AuctionHouse.CancelCommoditiesPurchase()
      notify(L.BUY_QUOTE_EXPIRED, true)
      clear(true)
    end
  end)
  return true
end

ns:On("COMMODITY_PRICE_UPDATED", function(_, total)
  local pending = Buy.pending
  if not (pending and pending.kind == "commodity" and pending.stage == "quote") then return end
  if total > pending.expected then
    -- someone was faster: the cheap units are gone, look again
    C_AuctionHouse.CancelCommoditiesPurchase()
    notify(L.BUY_PRICE_MOVED, true)
    clear(true)
    return
  end
  pending.total = total
  pending.stage = "confirm"
  notify(L.BUY_CONFIRM_HINT:format(Util.Comma(pending.units), Util.Money(total, true)))
end)

ns:On("COMMODITY_PRICE_UNAVAILABLE", function()
  local pending = Buy.pending
  if not (pending and pending.kind == "commodity") then return end
  notify(L.BUY_PRICE_MOVED, true)
  clear(true)
end)

ns:On("COMMODITY_PURCHASE_SUCCEEDED", function()
  local pending = Buy.pending
  if not (pending and pending.kind == "commodity" and pending.stage == "buying") then return end
  ns.Ledger:AddPurchase(pending.deal, pending.units, pending.total)
  Util.PlaySound("LOOT_WINDOW_COIN_SOUND")
  notify(L.BUY_DONE:format(pending.units, Util.Money(pending.total, true)))
  clear(true)
end)

ns:On("COMMODITY_PURCHASE_FAILED", function()
  local pending = Buy.pending
  if not (pending and pending.kind == "commodity") then return end
  notify(L.BUY_FAILED, true)
  clear(true)
end)

----------------------------------------------------------------------------
-- entry points (call these from a click handler only)

-- First click: buy the next auction (item) or ask for a quote (commodity).
function Buy:Next(deal)
  if self.pending then return false end
  if not AH.open then
    notify(L.MSG_NEED_AH, true)
    return false
  end
  local plan = self:Plan(deal)
  if not plan then
    notify(L.BUY_NOTHING, true)
    return false
  end
  if plan.commodity then return buyCommodity(deal, plan) end
  return buyItem(deal, plan)
end

-- Second click on a commodity: accept the quoted total.
function Buy:Confirm()
  local pending = self.pending
  if not (pending and pending.kind == "commodity" and pending.stage == "confirm") then return false end
  if GetMoney() < pending.total then
    notify(L.BUY_NO_MONEY, true)
    return false
  end
  pending.stage = "buying"
  C_AuctionHouse.ConfirmCommoditiesPurchase(pending.itemID, pending.units)
  notify(L.BUY_BIDDING)
  C_Timer.After(ITEM_TIMEOUT, function()
    if Buy.pending == pending then
      notify(L.BUY_NO_ANSWER, true)
      clear(true)
    end
  end)
  return true
end

function Buy:Cancel()
  local pending = self.pending
  if not pending then return end
  if pending.kind == "commodity" and pending.stage ~= "buying" then C_AuctionHouse.CancelCommoditiesPurchase() end
  notify(L.BUY_CANCELLED)
  clear(false)
end

ns:On("AUCTION_HOUSE_SHOW_ERROR", function()
  local pending = Buy.pending
  if not pending then return end
  if pending.kind == "commodity" and pending.stage ~= "buying" then C_AuctionHouse.CancelCommoditiesPurchase() end
  notify(L.BUY_FAILED, true)
  clear(true)
end)

ns:Listen("AH_CLOSED", function()
  Buy.pending = nil
  ns:Fire("BUY_STATE")
end)
