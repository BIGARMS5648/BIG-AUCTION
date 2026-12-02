-- BIG AUCTION - the ledger: what was bought, what it cost, what it made.
--
-- BigAuctionDB.ledger = {
--   inv    = { [key text] = { key, itemID, kind, qty, cost, sell, link } }  bought, not sold yet
--   log    = { { t, type = "buy" | "sell" | "vendor", key, itemID, qty, amount, profit, link } }  newest last
--   posted = { [auctionID] = { key, qty, unit, t } }  auctions created through the addon
--   totals = { spent, earned, profit, bought, sold }
-- }
local _, ns = ...

local Util, DB = ns.Util, ns.DB
local Ledger = {}
ns.Ledger = Ledger

local floor, min = math.floor, math.min

local LOG_LIMIT = 400

local function data()
  local ledger = ns.db.ledger
  ledger.inv = ledger.inv or {}
  ledger.log = ledger.log or {}
  ledger.posted = ledger.posted or {}
  ledger.totals = ledger.totals or {}
  local totals = ledger.totals
  totals.spent = totals.spent or 0
  totals.earned = totals.earned or 0
  totals.profit = totals.profit or 0
  totals.bought = totals.bought or 0
  totals.sold = totals.sold or 0
  return ledger
end
Ledger.Data = data

local function log(entry)
  local list = data().log
  entry.t = Util.Now()
  list[#list + 1] = entry
  while #list > LOG_LIMIT do table.remove(list, 1) end
end

----------------------------------------------------------------------------

function Ledger:AddPurchase(deal, quantity, total)
  local ledger = data()
  local id = tostring(deal.key)
  local entry = ledger.inv[id]
  if not entry then
    entry = { key = deal.key, itemID = deal.itemID, kind = deal.kind, qty = 0, cost = 0 }
    ledger.inv[id] = entry
  end
  entry.qty = entry.qty + quantity
  entry.cost = entry.cost + total
  entry.sell = deal.sell
  entry.kind = deal.kind
  entry.link = deal.link or entry.link
  entry.t = Util.Now()
  ledger.totals.spent = ledger.totals.spent + total
  ledger.totals.bought = ledger.totals.bought + quantity
  log({ type = "buy", key = deal.key, itemID = deal.itemID, qty = quantity, amount = total, link = deal.link })
  ns:Fire("LEDGER_UPDATED")
end

-- gross: what the buyer (or vendor) paid for the lot; mode "ah" takes the cut off
function Ledger:AddSale(key, quantity, gross, mode, faction)
  local ledger = data()
  local id = tostring(key)
  local entry = ledger.inv[id]
  -- "ah": gross before the auction house cut; "vendor" and "net": what was received
  local net = gross
  if mode == "ah" then net = floor(gross * (1 - DB:Cut(faction))) end
  local basis = 0
  local itemID = Util.ItemIDOfKey(key)
  local link
  if entry then
    local sold = min(quantity, entry.qty)
    if entry.qty > 0 then basis = floor(entry.cost * sold / entry.qty + 0.5) end
    entry.qty = entry.qty - sold
    entry.cost = entry.cost - basis
    link = entry.link
    if entry.qty <= 0 then ledger.inv[id] = nil end
  end
  local profit = net - basis
  ledger.totals.earned = ledger.totals.earned + net
  ledger.totals.profit = ledger.totals.profit + profit
  ledger.totals.sold = ledger.totals.sold + quantity
  log({
    type = mode == "vendor" and "vendor" or "sell",
    key = key, itemID = itemID, qty = quantity, amount = net, profit = profit, link = link,
  })
  ns:Fire("LEDGER_UPDATED")
  return profit
end

-- Stop tracking an item (used up, kept, sold elsewhere): its cost stays spent.
function Ledger:Drop(key)
  local ledger = data()
  if ledger.inv[tostring(key)] then
    ledger.inv[tostring(key)] = nil
    ns:Fire("LEDGER_UPDATED")
  end
end

function Ledger:Inventory()
  local list = {}
  for _, entry in pairs(data().inv) do list[#list + 1] = entry end
  return list
end

function Ledger:Totals()
  local ledger = data()
  local held = 0
  for _, entry in pairs(ledger.inv) do held = held + entry.cost end
  return ledger.totals, held
end

function Ledger:Reset()
  ns.db.ledger = {}
  data()
  ns:Fire("LEDGER_UPDATED")
end

----------------------------------------------------------------------------
-- auctions posted through the addon, and their sales

function Ledger:TrackPost(auctionID, key, quantity, unit, link)
  data().posted[auctionID] = { key = key, qty = quantity, unit = unit, t = Util.Now(), link = link }
end

-- The gold mail of a sold auction (Mail.lua): book it when it is one of ours
-- the owned list did not show as sold. net = price minus the auction house cut.
function Ledger:BookInvoice(itemName, quantity, net)
  local ledger = data()
  for id, post in pairs(ledger.posted) do
    local name = post.link and Util.NameFromLink(post.link)
    if not name then name = Util.ItemInfo(Util.ItemIDOfKey(post.key)) end
    if name == itemName and (post.qty == quantity or not quantity) then
      ledger.posted[id] = nil
      return self:AddSale(post.key, quantity or post.qty, net, "net")
    end
  end
  return nil
end

-- Sold auctions stay in the owned list until their gold is collected: each one
-- we posted is booked once.
local function checkOwned()
  if not (ns.AH and ns.AH.open) then return end
  local ledger = data()
  if next(ledger.posted) == nil then return end
  local owned = C_AuctionHouse.GetOwnedAuctions()
  if type(owned) ~= "table" then return end
  local sold = Enum.AuctionStatus and Enum.AuctionStatus.Sold or 1
  local alive = {}
  for i = 1, #owned do
    local auction = owned[i]
    local id = auction.auctionID
    local post = id and ledger.posted[id]
    if post then
      if auction.status == sold then
        local quantity = (auction.quantity and auction.quantity > 0) and auction.quantity or post.qty
        local unit = post.unit
        if auction.buyoutAmount and auction.buyoutAmount > 0 and quantity == 1 then unit = auction.buyoutAmount end
        Ledger:AddSale(post.key, quantity, unit * quantity, "ah")
        ledger.posted[id] = nil
      else
        alive[id] = true
      end
    end
  end
  -- forget posts that are neither listed nor sold any more (expired, cancelled, collected)
  if C_AuctionHouse.HasFullOwnedAuctionResults and C_AuctionHouse.HasFullOwnedAuctionResults() then
    local cutoff = Util.Now() - 3 * Util.DAY
    for id, post in pairs(ledger.posted) do
      if not alive[id] and (post.t or 0) < cutoff then ledger.posted[id] = nil end
    end
  end
end

ns:On("OWNED_AUCTIONS_UPDATED", checkOwned)

-- (Mine.lua asks for our auctions on every visit; the answer lands in checkOwned)

ns:Listen("DB_READY", data)
