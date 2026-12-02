-- BIG AUCTION - the deal finder.
--
-- Two kinds of gold arbitrage are looked for in every item's auctions:
--
--   flip    buy the cheapest price levels and relist them. The expected sale
--           price is the item's reference price (history, DB.lua) or one
--           undercut below the cheapest auction left after the purchase,
--           whichever is lower. Each bought level has to clear the minimum
--           return after the auction house cut.
--
--   vendor  auctions listed for less than a vendor pays. No risk, no cut.
--
-- Deals come out of a full scan exactly, or out of a quick scan as
-- "provisional" (lowest price only) until a live search confirms them.
local _, ns = ...

local Util, Stats, DB = ns.Util, ns.Stats, ns.DB
local Deals = {
  list = {}, -- deals, unsorted
  byId = {}, -- id -> deal
  snapshot = {}, -- price key -> { itemID, total, levels, link } of the last scan
  itemKeys = {}, -- price key -> auction house ItemKey (from browse results)
  keysByItem = {}, -- itemID -> list of ItemKeys (every variant)
}
ns.Deals = Deals

local floor, max, min, huge = math.floor, math.max, math.min, math.huge

local MAX_LEVELS = 12 -- price levels a flip may buy through
Deals.SNAPSHOT_LEVELS = MAX_LEVELS + 8 -- levels kept per item for re-evaluation
local VENDOR_LOOKUP_LIMIT = 500000 -- only look up vendor prices of items listed below 50g

----------------------------------------------------------------------------
-- evaluation (pure: used by the tests)

-- 1 low, 2 medium, 3 high
function Deals.Confidence(days, support)
  local hist = (days >= 7 and 3) or (days >= 3 and 2) or (days >= 1 and 1) or 0
  local sup = (support >= 10 and 2) or (support >= 3 and 1) or 0
  if hist == 3 or (hist >= 2 and sup >= 1) then return 3 end
  if (hist >= 1 and sup >= 1) or sup == 2 or hist >= 2 then return 2 end
  return 1
end

-- Demand check: a flip only pays once the items sell. perDay: estimated units
-- sold per day (Velocity.lua), nil while unknown. Returns the result with the
-- confidence adjusted, or nil when it would take too long to sell.
function Deals.ApplyDemand(result, perDay, settings)
  if not result then return nil end
  result.perDay = perDay
  if not perDay then return result end
  local days = perDay > 0 and (result.units / perDay) or huge
  result.sellDays = days
  if settings.hideSlow and days > 7 then return nil end
  if days <= 1 then
    result.conf = min(3, result.conf + 1)
  elseif days > 3 then
    result.conf = max(1, result.conf - 1)
  end
  return result
end

-- levels: price levels sorted ascending, own auctions removed
-- ctx: { ref = reference price or nil, days = days of history, cut = AH cut (0.05),
--        total = units listed (defaults to the levels' sum) }
-- settings: minProfit, minROI, maxSpend, maxShare, undercut
function Deals.EvaluateFlip(levels, ctx, settings)
  local count = #levels
  if count == 0 then return nil end
  local total = ctx.total or Stats.TotalQuantity(levels)
  if total <= 0 then return nil end
  local days = ctx.days or 0

  -- Never become the market: buy at most a share of what is listed. A cheap
  -- wall bigger than that is not a bargain, it is the new price. With a
  -- well-known price (3+ days of history) more is allowed, and the cheapest
  -- level always is: that is the classic snipe of a mispriced auction.
  local share = settings.maxShare / 100
  if days >= 3 then share = max(share, 0.6) end
  local cap = floor(total * share)
  if days >= 3 then cap = max(cap, levels[1].q) end

  local keep = 1 - ctx.cut
  local roi = settings.minROI / 100
  local ref = ctx.ref
  local best
  local units, cost = 0, 0

  for i = 1, min(count, MAX_LEVELS) do
    local level = levels[i]
    if units + level.q > cap then break end
    units = units + level.q
    cost = cost + level.q * level.p
    if settings.maxSpend > 0 and cost > settings.maxSpend then break end

    local sell = ref or huge
    local nextLevel = levels[i + 1]
    if nextLevel then sell = min(sell, nextLevel.p - settings.undercut) end
    if sell ~= huge and sell > 0 then
      local ceiling = sell * keep / (1 + roi)
      -- the levels are sorted: if the most expensive one clears, all do
      if level.p <= ceiling then
        local profit = floor(sell * keep) * units - cost
        if not best or profit > best.profit then
          best = {
            units = units,
            cost = cost,
            sell = sell,
            profit = profit,
            ceiling = floor(ceiling),
            levels = i,
            top = level.p,
          }
        end
      end
    end
  end

  if not best or best.profit < settings.minProfit then return nil end
  best.roi = best.profit / best.cost * 100
  best.support = Stats.Support(levels, best.levels + 1, 0.3)
  best.conf = Deals.Confidence(days, best.support)
  best.ref, best.days = ref, days
  return best
end

-- every unit listed below the vendor price
function Deals.EvaluateVendor(levels, vendorPrice, settings)
  if not vendorPrice or vendorPrice <= 0 then return nil end
  local units, cost, top, used = 0, 0, 0, 0
  for i = 1, #levels do
    local level = levels[i]
    if level.p >= vendorPrice then break end
    if settings.maxSpend > 0 and cost + level.q * level.p > settings.maxSpend then break end
    units = units + level.q
    cost = cost + level.q * level.p
    top = level.p
    used = i
  end
  if units == 0 then return nil end
  local profit = vendorPrice * units - cost
  if profit < settings.minProfit then return nil end
  return {
    units = units,
    cost = cost,
    sell = vendorPrice,
    profit = profit,
    ceiling = vendorPrice - 1,
    levels = used,
    top = top,
    roi = cost > 0 and (profit / cost * 100) or 0,
    conf = 3,
    support = 0,
  }
end

----------------------------------------------------------------------------
-- deal list

local KINDS = { "flip", "vendor" }

local function dealId(kind, key)
  return kind .. ":" .. tostring(key)
end

function Deals:IsIgnored(key)
  local ignored = ns.db.ignored
  return ignored[tostring(key)] or ignored[tostring(Util.ItemIDOfKey(key))] or false
end

local function remove(self, id)
  local deal = self.byId[id]
  if not deal then return end
  self.byId[id] = nil
  local list = self.list
  for i = 1, #list do
    if list[i] == deal then
      table.remove(list, i)
      break
    end
  end
end

local function put(self, kind, key, itemID, result, extra)
  local id = dealId(kind, key)
  if not result then
    remove(self, id)
    return nil
  end
  local deal = self.byId[id]
  if not deal then
    deal = { id = id, kind = kind, key = key, itemID = itemID }
    self.byId[id] = deal
    self.list[#self.list + 1] = deal
  end
  deal.units, deal.cost, deal.sell = result.units, result.cost, result.sell
  deal.profit, deal.roi, deal.ceiling = result.profit, result.roi, result.ceiling
  deal.top, deal.conf, deal.support = result.top, result.conf, result.support
  deal.ref, deal.days = result.ref, result.days
  deal.perDay, deal.sellDays = result.perDay, result.sellDays
  deal.unit = result.units > 0 and (result.cost / result.units) or 0
  if extra then
    for k, v in pairs(extra) do deal[k] = v end
  end
  return deal
end

local function context(key, total, faction)
  local rec = DB:Get(key)
  local ref, days = DB:Reference(rec)
  return { ref = ref, days = days or 0, cut = DB:Cut(faction), total = total, perDay = ns.Velocity.PerDay(rec) }
end

local function evaluateFlip(levels, ctx, settings)
  local flip = Deals.ApplyDemand(Deals.EvaluateFlip(levels, ctx, settings), ctx.perDay, settings)
  if flip and flip.conf < settings.minConfidence then return nil end
  return flip
end

-- Evaluate one item's price levels and file the resulting deals.
-- entry: { itemID, total, levels, link } (see Deals.snapshot)
function Deals:Collect(key, entry, time)
  if self:IsIgnored(key) then
    remove(self, dealId("flip", key))
    remove(self, dealId("vendor", key))
    return
  end
  local settings = ns.settings
  local itemID, levels = entry.itemID, entry.levels
  local extra = { provisional = false, time = time, link = entry.link }

  local flip = evaluateFlip(levels, context(key, entry.total), settings)
  local deal = put(self, "flip", key, itemID, flip, extra)
  if deal then deal.state, deal.live = nil, nil end

  local vendor
  if levels[1] and levels[1].p < VENDOR_LOOKUP_LIMIT then
    local price = DB:VendorPrice(itemID)
    if price then
      vendor = Deals.EvaluateVendor(levels, price, settings)
      if vendor and not DB:VendorAccepts(itemID) then vendor = nil end
    elseif ns.db.vendor[itemID] == nil then
      -- the vendor price is still loading: look again when it arrives
      local waiting = self.waitingVendor[itemID]
      if not waiting then
        waiting = {}
        self.waitingVendor[itemID] = waiting
      end
      waiting[key] = true
    end
  end
  deal = put(self, "vendor", key, itemID, vendor, extra)
  if deal then deal.state, deal.live = nil, nil end
end
Deals.waitingVendor = {}

-- A quick scan only knows the lowest price: file a provisional deal that a
-- live search has to confirm.
function Deals:CollectQuick(key, itemID, minPrice, quantity, time)
  if self:IsIgnored(key) then return end
  local settings = ns.settings
  local keep = 1 - DB:Cut()
  local rec = DB:Get(key)
  local ref, days = DB:Reference(rec)
  days = days or 0

  -- how many units there are at that price is unknown: even buying all of
  -- the listed ones must be able to reach the minimum profit
  local listed = max(1, quantity or 1)

  -- A deal a live search found gone makes room for a new one, unless the
  -- lowest price is still the one that was just checked.
  for _, kind in ipairs(KINDS) do
    local existing = self.byId[dealId(kind, key)]
    if existing and existing.state == "gone" then
      if existing.gonePrice == minPrice then return end
      remove(self, existing.id)
    end
  end

  if not self.byId[dealId("flip", key)] and ref then
    local ceiling = ref * keep / (1 + settings.minROI / 100)
    local profit = floor(ref * keep) - minPrice
    -- the supply behind the price is unknown too, so the confidence filter
    -- waits for the live search (Deals:ApplyLive)
    local conf = Deals.Confidence(days, 0)
    if minPrice <= ceiling and profit * listed >= settings.minProfit
      and (settings.maxSpend == 0 or minPrice <= settings.maxSpend) then
      put(self, "flip", key, itemID, {
        units = 1, cost = minPrice, sell = ref, profit = profit, roi = profit / minPrice * 100,
        ceiling = floor(ceiling), top = minPrice, conf = conf, support = 0, ref = ref, days = days,
      }, { provisional = true, time = time, listed = quantity })
    end
  end

  if not self.byId[dealId("vendor", key)] and minPrice < VENDOR_LOOKUP_LIMIT then
    local price = DB:VendorPrice(itemID)
    if price and minPrice < price and (price - minPrice) * listed >= settings.minProfit and DB:VendorAccepts(itemID) then
      local profit = price - minPrice
      put(self, "vendor", key, itemID, {
        units = 1, cost = minPrice, sell = price, profit = profit, roi = profit / minPrice * 100,
        ceiling = price - 1, top = minPrice, conf = 3, support = 0,
      }, { provisional = true, time = time, listed = quantity })
    end
  end
end

-- Re-evaluate a deal against the rows of a live search.
-- returns true while the deal still stands
function Deals:ApplyLive(deal, result, isSibling)
  -- an item can be a flip and a vendor deal at once: the same listing
  -- answers both, so the other one never shows numbers of the past
  if not isSibling then
    local other = self.byId[dealId(deal.kind == "flip" and "vendor" or "flip", deal.key)]
    if other and other.state ~= "verifying" then self:ApplyLive(other, result, true) end
  end
  local rows = {}
  local variant = Util.IsVariantKey(deal.key)
  for i = 1, #result.rows do
    local row = result.rows[i]
    if not row.own and (not variant or Util.KeyFromLink(row.link, deal.itemID) == deal.key) then
      rows[#rows + 1] = row
    end
  end
  local levels = Stats.Levels(rows)
  local settings = ns.settings
  local evaluated
  if deal.kind == "vendor" then
    evaluated = Deals.EvaluateVendor(levels, DB:VendorPrice(deal.itemID), settings)
  else
    evaluated = evaluateFlip(levels, context(deal.key, nil), settings)
  end
  deal.live = { rows = rows, commodity = result.commodity, itemKey = result.itemKey, time = GetTime() }
  deal.commodity = result.commodity

  -- the live listing is the truth: later re-evaluations (settings changes)
  -- must not bring back what a scan saw minutes ago
  local kept, total = {}, 0
  for i = 1, #levels do
    total = total + levels[i].q
    if i <= Deals.SNAPSHOT_LEVELS then kept[i] = levels[i] end
  end
  if total > 0 then
    self.snapshot[deal.key] = { itemID = deal.itemID, total = total, levels = kept, link = deal.link }
  else
    self.snapshot[deal.key] = nil
  end
  -- ... and neither must the "lowest price now" (tooltips, resale prices)
  local rec = DB:Get(deal.key)
  if rec then
    if levels[1] then
      rec.mn = levels[1].p
    else
      rec.q = 0
    end
  end

  if not evaluated then
    deal.state = "gone"
    deal.gonePrice = levels[1] and levels[1].p or 0
    deal.profit, deal.units, deal.cost = 0, 0, 0
    return false
  end
  put(self, deal.kind, deal.key, deal.itemID, evaluated, { provisional = false, state = "verified" })
  return true
end

function Deals:Remove(deal)
  remove(self, deal.id)
  ns:Fire("DEALS_UPDATED")
end

function Deals:Ignore(deal)
  ns.db.ignored[tostring(deal.key)] = true
  remove(self, dealId("flip", deal.key))
  remove(self, dealId("vendor", deal.key))
  ns:Fire("DEALS_UPDATED")
end

function Deals:Clear()
  self.list, self.byId, self.snapshot = {}, {}, {}
  self.waitingVendor = {}
  ns:Fire("DEALS_UPDATED")
end

-- Run every item of the last scan through the finder again (settings changed).
function Deals:Rebuild()
  if self.rebuilding then
    self.rebuildAgain = true
    return
  end
  self.rebuilding = true
  Util.Run(function()
    local time = self.snapshotTime
    for key, entry in pairs(self.snapshot) do
      self:Collect(key, entry, time)
      Util.Breathe()
    end
  end, function()
    self.rebuilding = false
    ns:Fire("DEALS_UPDATED")
    if self.rebuildAgain then
      self.rebuildAgain = false
      self:Rebuild()
    elseif ns.Buy then
      ns.Buy:VerifyTop(25)
    end
  end, function()
    self.rebuilding = false
  end)
end

function Deals:Summary()
  local settings = ns.settings
  local count, profit, cost = 0, 0, 0
  for i = 1, #self.list do
    local deal = self.list[i]
    if deal.state ~= "gone" and ((deal.kind == "flip" and settings.showFlip) or (deal.kind == "vendor" and settings.showVendor)) then
      count = count + 1
      profit = profit + deal.profit
      cost = cost + deal.cost
    end
  end
  return count, profit, cost
end

----------------------------------------------------------------------------
-- reactions

local rebuildSoon = Util.Debouncer(0.4, function() Deals:Rebuild() end)
local REBUILD_KEYS = {
  minProfit = true, minROI = true, maxSpend = true, maxShare = true, minConfidence = true, undercut = true, hideSlow = true,
}

ns:Listen("SETTINGS_CHANGED", function(key)
  if key == nil or REBUILD_KEYS[key] then
    if next(Deals.snapshot) then rebuildSoon() end
  elseif key == "showFlip" or key == "showVendor" then
    ns:Fire("DEALS_UPDATED")
  end
end)

local announce = Util.Debouncer(0.5, function() ns:Fire("DEALS_UPDATED") end)

-- a vendor price finished loading: look at the items that waited for it
ns:Listen("ITEM_INFO", function(itemID)
  local waiting = Deals.waitingVendor[itemID]
  if not waiting then return end
  Deals.waitingVendor[itemID] = nil
  local changed = false
  for key in pairs(waiting) do
    local entry = Deals.snapshot[key]
    if entry then
      Deals:Collect(key, entry, Deals.snapshotTime)
      changed = true
    end
  end
  if changed then announce() end
end)

ns:Listen("AH_CLOSED", function()
  -- auction IDs die with the session; the numbers stay for reading
  for i = 1, #Deals.list do
    local deal = Deals.list[i]
    deal.live = nil
    if deal.state == "verifying" then deal.state = nil end
  end
end)
