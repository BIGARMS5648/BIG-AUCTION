-- BIG AUCTION test suite. Run from the repository root:
--
--   lua5.1 tests/run.lua            (Korean client)
--   lua5.1 tests/run.lua enUS       (English client)
--
-- Loads the addon into the mock client (tests/wow_mock.lua) and plays through
-- a whole session: scan, find deals, buy, resell, vendor, settings.
MOCK_ROOT = "tests"
local M = dofile("tests/wow_mock.lua")
M.locale = arg and arg[1] or "koKR"
M.install()

local ADDON_DIR = "BigAuction"
local runScript = M.runScript

----------------------------------------------------------------------------
-- tiny test framework

local passed, failed = 0, {}
local current

local function check(condition, message)
  if not condition then error(message or "check failed", 2) end
end

local function equal(actual, expected, what)
  if actual ~= expected then
    error(("%s: expected %s, got %s"):format(what or "value", tostring(expected), tostring(actual)), 2)
  end
end

local function test(name, fn)
  current = name
  local errorsBefore = #M.errors
  local ok, err = xpcall(fn, function(e) return debug.traceback(tostring(e), 2) end)
  if ok and #M.errors > errorsBefore then
    ok, err = false, "the addon raised an error:\n" .. table.concat(M.errors, "\n", errorsBefore + 1)
  end
  if ok then
    passed = passed + 1
  else
    failed[#failed + 1] = { name, err }
    io.write("FAIL  ", name, "\n", tostring(err), "\n\n")
  end
end

----------------------------------------------------------------------------
-- the world

local G = 10000 -- copper per gold
local S = 100

-- stackable trade goods (commodities)
M.addItem(2589, { name = "Linen Cloth", quality = 1, classID = 7, sellPrice = 13, commodity = true, stack = 200 })
M.addItem(2838, { name = "Heavy Stone", quality = 1, classID = 7, sellPrice = 60 * S, commodity = true, stack = 20 })
M.addItem(2770, { name = "Copper Ore", quality = 1, classID = 7, sellPrice = 5, commodity = true, stack = 20 })
M.addItem(3356, { name = "Kingsblood", quality = 1, classID = 7, sellPrice = 30, commodity = true, stack = 20, cached = false })
-- gear
M.addItem(15210, { name = "Raider's Blade", quality = 2, classID = 2, sellPrice = 40 * S, itemLevel = 30 })
M.addItem(9801, { name = "Superior Cloak", quality = 2, classID = 4, sellPrice = 10 * S, itemLevel = 22 })
M.addItem(4446, { name = "Blackvenom Blade", quality = 3, classID = 2, sellPrice = 80 * S, itemLevel = 32 })
M.addItem(13099, { name = "Lone Relic", quality = 3, classID = 4, sellPrice = 50 * S, itemLevel = 40 })

-- Linen Cloth: 3 units far below a deep wall at 1g
M.addAuction(2589, 3, 20 * S)
for _ = 1, 10 do M.addAuction(2589, 20, 1 * G) end
-- Heavy Stone: 5 units below what a vendor pays (60s), the rest at 2g
local stoneDeal = M.addAuction(2838, 5, 30 * S)
for _ = 1, 4 do M.addAuction(2838, 10, 2 * G) end
-- Copper Ore: a healthy market without any deal
for i = 1, 12 do M.addAuction(2770, 20, 50 * S + i) end
-- Kingsblood: nothing special, but the client has not cached the item yet
for i = 1, 6 do M.addAuction(3356, 10, 80 * S + i) end
-- Raider's Blade: one at 5g, four around 30g
local bladeDeal = M.addAuction(15210, 1, 5 * G)
for i = 1, 4 do M.addAuction(15210, 1, 30 * G + i * S) end
-- Superior Cloak "of the Test" (bonus 12721): one at 2g, three at 20g;
-- another suffix of the same item at 50g must not be mixed in
M.addAuction(9801, 1, 2 * G, { bonus = "12721" })
for i = 1, 3 do M.addAuction(9801, 1, 20 * G + i, { bonus = "12721" }) end
for i = 1, 5 do M.addAuction(9801, 1, 50 * G + i, { bonus = "555" }) end
-- Blackvenom Blade: the cheapest one is our own auction
M.addAuction(4446, 1, 1 * G, { owner = "Me" })
for i = 1, 4 do M.addAuction(4446, 1, 40 * G + i) end
-- Lone Relic: a single listing, nothing to compare it with
M.addAuction(13099, 1, 10 * G)
-- filler: a few hundred ordinary items to make the scan work in slices
for id = 50000, 50299 do
  M.addItem(id, { name = "Filler " .. id, quality = 1, classID = 7, sellPrice = 1, commodity = true })
  for i = 1, 4 do M.addAuction(id, 5, 10 * S + (id % 7) * S + i) end
end

----------------------------------------------------------------------------
-- load

local ns
test("the addon loads without errors", function()
  ns = M.loadAddon(ADDON_DIR, "BigAuction")
  M.fireEvent("ADDON_LOADED", "SomeOtherAddon")
  check(ns.db == nil, "saved variables initialised for another addon's load event")
  M.fireEvent("ADDON_LOADED", "BigAuction")
  M.fireEvent("PLAYER_LOGIN")
  check(type(BigAuctionDB) == "table", "BigAuctionDB missing")
  equal(ns.settings.minROI, 20, "default minROI")
  check(type(SlashCmdList.BIGAUCTION) == "function", "slash command missing")
  equal(#M.unknownEvents, 0, "events the client does not know: " .. table.concat(M.unknownEvents, ", "))
end)

if not ns then
  io.write("the addon failed to load, stopping\n")
  os.exit(1)
end

local Util, Stats, DB, Deals, Scan, Buy, Ledger, Sell, AH = ns.Util, ns.Stats, ns.DB, ns.Deals, ns.Scan, ns.Buy, ns.Ledger, ns.Sell, ns.AH
local L = ns.L

----------------------------------------------------------------------------
-- pure logic

test("Util: money, numbers, links", function()
  local function plain(text) return (text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  equal(plain(Util.Money(123456)), "12g 34s", "money")
  equal(plain(Util.Money(123456, true)), "12g 34s 56c", "precise money")
  equal(plain(Util.Money(99)), "99c", "copper")
  equal(plain(Util.Money(250)), "2s 50c", "silver")
  equal(plain(Util.Money(12345678)), "1,234g", "large money")
  equal(plain(Util.Money(-250)), "-2s 50c", "negative money")
  equal(Util.Comma(1234567), "1,234,567", "comma")
  equal(Util.Comma(999), "999", "comma small")
  equal(Util.GoldNumber(15000), "1.5", "gold number")
  equal(Util.GoldNumber(10000), "1", "gold number whole")

  local link = "|cff1eff00|Hitem:9801::::::::60::::1:12721:::::|h[Superior Cloak of the Monkey]|h|r"
  local itemID, bonus = Util.ParseLink(link)
  equal(itemID, 9801, "itemID")
  equal(bonus, "12721", "bonus")
  equal(Util.KeyFromLink(link, 9801), "9801:12721", "variant key")
  equal(Util.NameFromLink(link), "Superior Cloak of the Monkey", "name")
  local plainLink = "|cffffffff|Hitem:2589::::::::60::::0:::::|h[Linen Cloth]|h|r"
  equal(Util.KeyFromLink(plainLink, 2589), 2589, "plain key")
  -- the preview bonus is not a suffix
  equal(Util.KeyFromLink("|Hitem:9801::::::::60::::1:3524:::::|h[x]|h", 9801), 9801, "preview bonus")
  equal(Util.KeyFromLink(nil, 77), 77, "missing link")
  equal(Util.ItemIDOfKey("9801:12721"), 9801, "itemID of key")
  equal(Util.ItemIDOfKey(2589), 2589, "itemID of numeric key")
end)

local function lots(...)
  local list = {}
  local args = { ... }
  for i = 1, #args, 2 do list[#list + 1] = { p = args[i], q = args[i + 1] } end
  return list
end

test("Stats: market value ignores outliers", function()
  equal(Stats.MarketValue(lots(10, 1, 100, 1, 100, 1, 100, 1, 100, 1, 100, 1, 100, 1)), 100, "one cheap outlier")
  equal(Stats.MarketValue(lots(50, 20, 100, 100)), 50, "a cheap wall is the market")
  equal(Stats.MarketValue(lots(100, 1)), 100, "single auction")
  equal(Stats.MarketValue(lots(10, 1, 100, 1)), 10, "two auctions: the cheaper one")
  equal(Stats.MarketValue({}), nil, "no auctions")
  equal(Stats.MarketValue(lots(100, 5, 110, 5, 5000, 1)), 100, "the cheap end sets the value, not an expensive outlier")
  equal(Stats.MarketValue(lots(100, 2, 110, 2, 5000, 1)), 105, "small market: outlier dropped")
  equal(Stats.Median({ 5, 1, 9 }), 5, "median odd")
  equal(Stats.Median({ 4, 2 }), 3, "median even")
  local levels = Stats.Levels(lots(10, 1, 10, 2, 20, 5))
  equal(#levels, 2, "levels")
  equal(levels[1].q, 3, "merged quantity")
  equal(Stats.Support(levels, 2, 0.3), 5, "support")
end)

local SETTINGS = { minProfit = 100, minROI = 20, maxSpend = 0, maxShare = 35, undercut = 1 }

test("Deals: flip evaluation", function()
  -- one cheap auction in front of a wall: buy it, sell one copper under the wall
  local deal = Deals.EvaluateFlip(lots(1000, 1, 5000, 10), { ref = 5000, days = 5, cut = 0.05 }, SETTINGS)
  check(deal, "expected a deal")
  equal(deal.units, 1, "units")
  equal(deal.sell, 4999, "sale price")
  equal(deal.profit, math.floor(4999 * 0.95) - 1000, "profit")
  equal(deal.conf, 3, "confidence")

  -- the reference price caps the expected sale price
  deal = Deals.EvaluateFlip(lots(1000, 1, 50000, 10), { ref = 3000, days = 5, cut = 0.05 }, SETTINGS)
  equal(deal.sell, 3000, "capped by the reference")

  -- two cheap levels: the second only pays off because the first goes too
  deal = Deals.EvaluateFlip(lots(4000, 1, 5000, 1, 10000, 20), { ref = 10000, days = 5, cut = 0.05 }, SETTINGS)
  equal(deal.units, 2, "buys through both levels")
  equal(deal.cost, 9000, "cost")

  -- a cheap wall bigger than the allowed share of the supply is the market, not a deal
  deal = Deals.EvaluateFlip(lots(1000, 60, 5000, 40), { ref = nil, days = 0, cut = 0.05 }, SETTINGS)
  check(deal == nil, "must not buy 60% of the supply")

  -- nothing to compare with: no history, no other auction
  check(Deals.EvaluateFlip(lots(1000, 1), { ref = nil, days = 0, cut = 0.05 }, SETTINGS) == nil, "no information")
  -- history alone carries a snipe
  deal = Deals.EvaluateFlip(lots(1000, 1), { ref = 9000, days = 8, cut = 0.05 }, SETTINGS)
  check(deal and deal.sell == 9000, "snipe against history")

  -- the neutral auction house keeps 15%
  local faction = Deals.EvaluateFlip(lots(1000, 1, 1400, 10), { ref = 1400, days = 5, cut = 0.05 }, SETTINGS)
  local neutral = Deals.EvaluateFlip(lots(1000, 1, 1400, 10), { ref = 1400, days = 5, cut = 0.15 }, SETTINGS)
  check(faction ~= nil and neutral == nil, "the cut decides marginal deals")

  -- thresholds
  local strict = { minProfit = 100, minROI = 500, maxSpend = 0, maxShare = 35, undercut = 1 }
  check(Deals.EvaluateFlip(lots(1000, 1, 5000, 10), { ref = 5000, days = 5, cut = 0.05 }, strict) == nil, "minROI")
  local poor = { minProfit = 100, minROI = 20, maxSpend = 500, maxShare = 35, undercut = 1 }
  check(Deals.EvaluateFlip(lots(1000, 1, 5000, 10), { ref = 5000, days = 5, cut = 0.05 }, poor) == nil, "maxSpend")
  equal(Deals.Confidence(0, 0), 1, "no backing")
  equal(Deals.Confidence(1, 5), 2, "first day with supply")
  equal(Deals.Confidence(7, 0), 3, "a week of history")
end)

test("Deals: vendor evaluation", function()
  local deal = Deals.EvaluateVendor(lots(100, 5, 300, 2, 900, 9), 500, SETTINGS)
  equal(deal.units, 7, "everything below the vendor price")
  equal(deal.profit, 5 * 400 + 2 * 200, "profit")
  check(Deals.EvaluateVendor(lots(600, 5), 500, SETTINGS) == nil, "nothing below vendor")
  check(Deals.EvaluateVendor(lots(100, 5), nil, SETTINGS) == nil, "no vendor price")
end)

test("DB: history rolls over days and yields a reference price", function()
  local house = { items = {} }
  local day = Util.DAY
  local t0 = 1796000000
  DB:Observe(house, 1, { ts = t0, mv = 1000, mn = 900, q = 10, n = 3 })
  DB:Observe(house, 1, { ts = t0 + 60, mv = 1200, mn = 800, q = 12, n = 4 })
  local rec = house.items[1]
  local history = DB:History(rec)
  equal(#history, 1, "one day")
  equal(history[1].mv, 1100, "day average")
  equal(history[1].mn, 800, "day minimum")
  for i = 1, 4 do DB:Observe(house, 1, { ts = t0 + i * day, mv = 2000, mn = 1900, q = 5, n = 2 }) end
  history = DB:History(rec)
  equal(#history, 5, "five days")
  equal(history[1].mv, 1100, "first day kept")
  local ref, days, source = DB:Reference(rec)
  equal(ref, 2000, "median of the daily market values")
  equal(days, 5, "days")
  equal(source, "mv", "source")
  -- falling prices: the last three days win
  for i = 5, 7 do DB:Observe(house, 1, { ts = t0 + i * day, mv = 500, mn = 450, q = 5, n = 2 }) end
  equal((DB:Reference(rec)), 500, "recent median when prices fall")
  -- retention
  DB:Observe(house, 1, { ts = t0 + 100 * day, mv = 700, mn = 650, q = 1, n = 1 })
  check(#DB:History(rec) <= 2, "old days dropped")
  -- quick scans only: needs three days of lowest prices
  DB:Observe(house, 2, { ts = t0, mn = 100, q = 1 })
  check(DB:Reference(house.items[2]) == nil, "one day of minimums is not enough")
  DB:Observe(house, 2, { ts = t0 + day, mn = 120, q = 1 })
  DB:Observe(house, 2, { ts = t0 + 2 * day, mn = 110, q = 1 })
  equal((DB:Reference(house.items[2])), 110, "median of the minimums")
end)

----------------------------------------------------------------------------
-- a session at the auction house

local function dealFor(kind, key)
  return Deals.byId[kind .. ":" .. tostring(key)]
end

local frame

test("opening the auction house starts a full scan that finds the planted deals", function()
  M.openAuctionHouse()
  equal(AH.faction, "Alliance", "house faction")
  M.advance(1)
  equal(Scan.state, "full-wait", "scan state")
  M.advance(40)
  equal(Scan.state, nil, "scans finished")
  equal(M.replicateCalls, 1, "ReplicateItems calls")
  check((M.browseQueries or 0) >= 1, "the quick scan did not follow the full scan")

  local house = DB:Current()
  check(house and house.lastFull and house.lastQuick, "scan times not recorded")
  equal(house.items[2589].mv, 1 * G, "Linen Cloth market value")
  equal(house.items[2589].mn, 20 * S, "Linen Cloth lowest price")
  equal(house.items[2589].q, 203, "Linen Cloth quantity")
  check(DB:CountItems() >= 305, "items recorded: " .. DB:CountItems())

  local linen = dealFor("flip", 2589)
  check(linen, "Linen Cloth flip missing")
  equal(linen.units, 3, "Linen units")
  equal(linen.cost, 3 * 20 * S, "Linen cost")
  equal(linen.sell, 1 * G - 1, "Linen sale price")
  equal(linen.profit, math.floor((G - 1) * 0.95) * 3 - 6000, "Linen profit")

  local stone = dealFor("vendor", 2838)
  check(stone, "Heavy Stone vendor deal missing")
  equal(stone.units, 5, "stone units")
  equal(stone.profit, 5 * (60 * S - 30 * S), "stone profit")

  local blade = dealFor("flip", 15210)
  check(blade, "Raider's Blade flip missing")
  equal(blade.cost, 5 * G, "blade cost")

  local cloak = dealFor("flip", "9801:12721")
  check(cloak, "suffix variant flip missing")
  equal(cloak.cost, 2 * G, "cloak cost")
  check(cloak.sell < 21 * G, "the other suffix leaked into the price: " .. cloak.sell)
  check(dealFor("flip", "9801:555") == nil, "the 50g suffix is not a deal")
  check(dealFor("flip", 9801) == nil, "variants must not land on the base item")

  check(dealFor("flip", 4446) == nil, "our own auction was offered as a deal")
  check(dealFor("flip", 13099) == nil, "a lone listing is not a deal")
  check(dealFor("flip", 2770) == nil, "a normal market is not a deal")
end)

test("the best deals were confirmed against the live listings", function()
  M.advance(30)
  check(not AH:IsBusy(), "queries still pending")
  for _, id in ipairs({ "flip:2589", "vendor:2838", "flip:15210", "flip:9801:12721" }) do
    local deal = Deals.byId[id]
    check(deal, id .. " disappeared")
    equal(deal.state, "verified", id .. " state")
    check(deal.live and #deal.live.rows > 0, id .. " has no live rows")
  end
  equal(Deals.byId["flip:2589"].commodity, true, "Linen is a commodity")
  equal(Deals.byId["flip:15210"].commodity, false, "the blade is not")
  equal(M.bids or 0, 0, "nothing may be bought without a click")
end)

test("the window opened with the auction house and lists the deals", function()
  frame = ns.Main.frame
  check(frame and frame:IsShown(), "window not shown")
  check(ns.Main:IsShown("deals"), "deals page not shown")
  check(M.findText(frame, "Linen Cloth"), "Linen Cloth row missing")
  check(M.findText(frame, "Raider's Blade"), "blade row missing")
  check(M.findText(frame, "Superior Cloak of the Test"), "variant row missing")
  check(M.findText(frame, L.CARD_PROFIT), "summary card missing")
  -- every widget can be hovered without errors (tooltips)
  M.walk(frame, function(object)
    if object.scripts and object.scripts.OnEnter and object:IsVisible() then M.hover(object) end
  end)
end)

local function buyButton()
  local button = ns.Main.pages.deals.ui.detail.body.buy
  check(button and button:IsVisible(), "buy button not visible")
  return button
end

-- click the row of a deal in the list (an item can have a flip and a vendor row)
local function selectDeal(id)
  local list = ns.Main.pages.deals.ui.table
  for _, row in ipairs(list.rows) do
    if row:IsVisible() and row.item and row.item.id == id then
      M.click(row)
      M.advance(2)
      return row
    end
  end
  error("no visible row for " .. id, 2)
end

test("buying an item takes exactly one click per auction", function()
  local moneyBefore = M.money
  selectDeal("flip:15210")
  local deal = Deals.byId["flip:15210"]
  local plan = Buy:Plan(deal)
  check(plan and not plan.commodity, "no purchase plan")
  equal(plan.first.id, bladeDeal.id, "auction to buy")

  -- the addon must not be able to buy on its own
  local ok, err = pcall(Buy.Next, Buy, deal)
  check(not ok and tostring(err):find("hardware event"), "PlaceBid went through without a click")
  Buy.pending = nil

  local button = buyButton()
  equal(button.action, "buy", "buy button action")
  M.click(button)
  equal(M.bids, 1, "bids placed")
  M.advance(3)
  equal(M.money, moneyBefore - 5 * G, "money after the purchase")
  local entry = Ledger.Data().inv["15210"]
  check(entry and entry.qty == 1 and entry.cost == 5 * G, "purchase not in the ledger")
  equal(Ledger.Data().totals.spent, 5 * G, "total spent")
  M.advance(10)
  local after = Deals.byId["flip:15210"]
  check(after == nil or after.state == "gone" or after.cost > 5 * G, "the bought auction is still offered")
  equal(M.bids, 1, "no further bids without a click")
end)

test("buying a commodity asks for a quote and a confirmation", function()
  local moneyBefore = M.money
  selectDeal("flip:2589")
  local deal = Deals.byId["flip:2589"]
  local plan = Buy:Plan(deal)
  check(plan and plan.commodity, "no commodity plan")
  equal(plan.units, 3, "units")
  local button = buyButton()
  equal(button.action, "buy", "buy button action")
  M.click(button)
  M.advance(1)
  check(Buy.pending and Buy.pending.stage == "confirm", "no quote")
  equal(button.action, "confirm", "the button turned into the confirmation")
  equal(Buy.pending.total, 3 * 20 * S, "quoted total")
  equal(M.money, moneyBefore, "money moved before the confirmation")
  check(M.findButton(frame, L.BTN_CANCEL), "cancel button missing")
  M.click(button) -- now the confirm button
  M.advance(3)
  equal(M.money, moneyBefore - 60 * S, "money after the purchase")
  local entry = Ledger.Data().inv["2589"]
  check(entry and entry.qty == 3 and entry.cost == 60 * S, "commodity purchase not in the ledger")
  M.advance(10)
  local after = Deals.byId["flip:2589"]
  check(after == nil or after.state == "gone", "the bought cloth is still offered")
end)

test("a quote that moved is refused", function()
  selectDeal("vendor:2838")
  local deal = Deals.byId["vendor:2838"]
  check(Buy:Plan(deal), "no plan")
  -- someone buys one of the five cheap stones before we click
  stoneDeal.count, stoneDeal.buyout = 4, 4 * 30 * S
  local moneyBefore = M.money
  local button = buyButton()
  M.click(button)
  M.advance(2)
  check(Buy.pending == nil, "a moved quote must not wait for a confirmation")
  equal(M.money, moneyBefore, "money")
  M.advance(10)
  deal = Deals.byId["vendor:2838"]
  check(deal and deal.state == "verified" and deal.units == 4, "the deal was not re-evaluated to 4 units: state "
    .. tostring(deal and deal.state) .. ", units " .. tostring(deal and deal.units) .. ", message " .. tostring(Buy.message))
  -- now buy what is left
  equal(button.action, "buy", "buy button action")
  M.click(button)
  M.advance(1)
  M.click(button)
  M.advance(3)
  equal(M.money, moneyBefore - 4 * 30 * S, "money after buying the rest")
  equal(Ledger.Data().inv["2838"].kind, "vendor", "kept as a vendor deal")
end)

test("a suffix variant is bought under its own auction house key", function()
  local moneyBefore = M.money
  selectDeal("flip:9801:12721")
  local deal = Deals.byId["flip:9801:12721"]
  local plan = Buy:Plan(deal)
  check(plan, "no plan for the variant")
  equal(plan.first.p, 2 * G, "variant price")
  M.click(buyButton())
  M.advance(3)
  equal(M.money, moneyBefore - 2 * G, "money")
  check(Ledger.Data().inv["9801:12721"], "variant purchase not in the ledger")
end)

test("ignoring a deal hides the item for good", function()
  -- plant a fresh deal and find it with a quick scan
  M.addAuction(2770, 5, 1 * S)
  Scan:StartQuick()
  M.advance(40)
  local deal = Deals.byId["flip:2770"]
  check(deal, "the quick scan did not find the copper deal")
  equal(deal.state, "verified", "confirmed after the quick scan")
  equal(deal.units, 5, "units known after the live search")
  Deals:Ignore(deal)
  check(Deals.byId["flip:2770"] == nil, "still listed")
  Scan:StartQuick()
  M.advance(40)
  check(Deals.byId["flip:2770"] == nil, "an ignored item came back")
  ns.db.ignored = {}
end)

test("queries the client swallows are sent again", function()
  M.dropQueries = 2
  Scan:StartQuick()
  M.advance(60)
  equal(Scan.state, nil, "the quick scan did not finish")
  check(Deals.byId["flip:2770"], "the copper deal was not found after the retries")
end)

----------------------------------------------------------------------------
-- reselling

test("bought items are posted from the bags and their sale is booked", function()
  -- collect the mail
  M.bags[0][1] = { itemID = 15210, count = 1 }
  M.bags[0][2] = { itemID = 2589, count = 3 }
  M.bags[0][3] = { itemID = 9801, count = 1, bonus = "12721" }
  M.bags[0][4] = { itemID = 2838, count = 4 }
  M.bags[0][5] = { itemID = 2589, count = 7, bound = true } -- soulbound things are never touched
  M.fireEvent("BAG_UPDATE_DELAYED")
  ns.Main:Show("resell")
  M.advance(15)
  check(M.findText(frame, "Raider's Blade"), "blade not on the resell page")
  local cloak = Sell:Suggest(Ledger.Data().inv["9801:12721"])
  equal(cloak, 20 * G, "variant resale price: one copper under its own suffix, not the price paid")
  local suggested = Sell:Suggest(Ledger.Data().inv["15210"])
  check(suggested > 5 * G and suggested < 31 * G, "odd blade price " .. suggested)
  equal(suggested, 30 * G + S - 1, "one copper under the cheapest competitor")

  local bladeRow = M.findButton(frame, "Raider's Blade")
  local post
  M.walk(bladeRow, function(object)
    if object.objectType == "Button" and object ~= bladeRow and object.scripts.OnClick then post = object end
  end)
  check(post, "post button missing")
  local moneyBefore = M.money
  M.click(post)
  M.advance(2)
  equal(M.posted, 1, "auctions created")
  check(M.bags[0][1] == nil, "the blade is still in the bag")
  local posted
  for id, entry in pairs(Ledger.Data().posted) do
    if entry.key == 15210 then posted = id end
  end
  check(posted, "the post is not tracked")

  -- a buyer takes it
  M.sellOwned(posted)
  M.fireEvent("OWNED_AUCTIONS_UPDATED")
  local totals = Ledger.Data().totals
  local net = math.floor(suggested * 0.95)
  equal(totals.earned, net, "earned")
  equal(totals.profit, net - 5 * G, "profit")
  check(Ledger.Data().inv["15210"] == nil, "sold item still in the inventory")
  check(Ledger.Data().posted[posted] == nil, "sold post still tracked")
  equal(M.money, moneyBefore, "the mock does not pay out; the addon must not touch gold")

  -- the same sale is never booked twice
  M.fireEvent("OWNED_AUCTIONS_UPDATED")
  equal(Ledger.Data().totals.earned, net, "booked twice")
end)

test("commodities are posted by quantity, soulbound stacks stay out of it", function()
  local row = M.findButton(frame, "Linen Cloth")
  local post
  M.walk(row, function(object)
    if object.objectType == "Button" and object ~= row and object.scripts.OnClick then post = object end
  end)
  M.click(post)
  M.advance(2)
  equal(M.posted, 2, "auctions created")
  check(M.bags[0][2] == nil, "cloth still in the bag")
  equal(M.bags[0][5].count, 7, "the soulbound stack was touched")
end)

test("vendor deals are sold at a merchant, one click", function()
  M.merchantOpen = true
  MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
  M.fireEvent("MERCHANT_SHOW")
  M.advance(1)
  local prompt
  M.walk(MerchantFrame, function(object)
    if object.objectType == "Button" and object.scripts.OnClick then prompt = object end
  end)
  check(prompt and prompt:IsVisible(), "merchant prompt missing")
  local moneyBefore = M.money
  local profitBefore = Ledger.Data().totals.profit
  M.click(prompt)
  M.advance(3)
  equal(M.vendored, 4, "stones sold")
  equal(M.money, moneyBefore + 4 * 60 * S, "vendor gold")
  equal(Ledger.Data().totals.profit - profitBefore, 4 * (60 * S - 30 * S), "vendor profit")
  check(Ledger.Data().inv["2838"] == nil, "vendored item still in the inventory")
  check(M.bags[0][3] ~= nil, "a flip item was vendored")
  M.merchantOpen = false
  M.fireEvent("MERCHANT_CLOSED")
end)

----------------------------------------------------------------------------
-- pages, settings, tooltips

test("every page builds and refreshes", function()
  for _, id in ipairs({ "ledger", "settings", "resell", "deals" }) do
    ns.Main:Show(id)
    M.advance(1)
    check(ns.Main:IsShown(id), id .. " not shown")
    M.walk(frame, function(object)
      if object.scripts and object.scripts.OnEnter and object:IsVisible() then M.hover(object) end
    end)
  end
  ns.Main:Show("ledger")
  M.advance(1)
  check(M.findText(frame, L.LOG_BUY), "ledger rows missing")
  check(M.findText(frame, L.LOG_VENDOR), "vendor sale missing in the ledger")
end)

test("settings change the deal list at once", function()
  ns.Main:Show("settings")
  M.advance(1)
  local count = Deals:Summary()
  check(count >= 1, "no deals left to test with")
  ns:Set("minProfit", 100000 * G)
  M.advance(3)
  equal((Deals:Summary()), 0, "deals after raising the minimum profit")
  ns:Set("minProfit", 1 * G)
  M.advance(3)
  equal((Deals:Summary()), count, "deals after restoring the minimum profit")

  -- switches, sliders and inputs work when used
  local toggled = 0
  M.walk(frame, function(object)
    if object:IsVisible() and object.objectType == "Button" and object.knob then
      local before = object.on
      M.click(object)
      check(object.on ~= before, "switch did not toggle")
      M.click(object)
      toggled = toggled + 1
    elseif object:IsVisible() and object.objectType == "Slider" then
      local low, high = object:GetMinMaxValues()
      runScript(object, "OnValueChanged", high, true)
      runScript(object, "OnValueChanged", low, true)
    elseif object:IsVisible() and object.objectType == "EditBox" then
      object:SetFocus()
      object:SetText("3")
      runScript(object, "OnEnterPressed")
    end
  end)
  check(toggled >= 8, "switches found: " .. toggled)
  ns:ResetSettings()
  M.advance(3)
  equal(ns.settings.minProfit, ns.defaults.minProfit, "defaults restored")
end)

test("item tooltips show the stored prices", function()
  check(#M.tooltipPostCalls == 1, "tooltip hook not installed")
  GameTooltip:SetOwner(UIParent, "ANCHOR_RIGHT")
  M.tooltipPostCalls[1](GameTooltip, { id = 2770 })
  check(#GameTooltip.lines >= 3, "no price lines added")
  local text = ""
  for _, line in ipairs(GameTooltip.lines) do text = text .. table.concat(line, " ") .. "\n" end
  check(text:find(ns.title, 1, true), "tooltip header missing")
  -- unknown items and odd data leave the tooltip alone
  GameTooltip:SetOwner(UIParent, "ANCHOR_RIGHT")
  M.tooltipPostCalls[1](GameTooltip, { id = 424242 })
  M.tooltipPostCalls[1](GameTooltip, {})
  M.tooltipPostCalls[1](GameTooltip, nil)
  equal(#GameTooltip.lines, 0, "lines for an unknown item")
end)

test("slash commands and the minimap button", function()
  SlashCmdList.BIGAUCTION("help")
  check(#M.chat > 0, "no help output")
  frame:Hide()
  SlashCmdList.BIGAUCTION("")
  check(frame:IsShown(), "/ba did not open the window")
  BigAuction_OnAddonCompartmentClick()
  check(not frame:IsShown(), "addon menu click did not close the window")
  check(BigAuctionMinimapButton and BigAuctionMinimapButton:IsShown(), "minimap button missing")
  M.click(BigAuctionMinimapButton)
  check(frame:IsShown(), "minimap button did not open the window")
  M.hover(BigAuctionMinimapButton)
  BigAuction_OnAddonCompartmentEnter(nil, BigAuctionMinimapButton)
  BigAuction_OnAddonCompartmentLeave()
end)

----------------------------------------------------------------------------
-- cooldown, closing, reopening

test("the full scan respects the 15 minute limit", function()
  check(Scan:FullCooldown() > 0, "no cooldown after a full scan")
  local calls = M.replicateCalls
  check(Scan:StartFull() == false, "a second full scan started")
  equal(M.replicateCalls, calls, "ReplicateItems called during the cooldown")
end)

test("closing and reopening the auction house", function()
  ns.Main:Show("deals")
  ns.Main.autoOpened = true
  M.closeAuctionHouse()
  M.advance(2)
  check(not frame:IsShown(), "the window stayed open")
  check(not AH:IsBusy(), "queries left after closing")
  equal(Scan.state, nil, "scan state after closing")
  local calls, browses = M.replicateCalls, M.browseQueries
  M.openAuctionHouse()
  M.advance(40)
  equal(M.replicateCalls, calls, "full scan during the cooldown")
  check(M.browseQueries > browses, "no quick scan on reopening")
  check(frame:IsShown(), "the window did not reopen")
  -- after the cooldown a full scan runs again
  M.closeAuctionHouse()
  M.advance(900)
  M.openAuctionHouse()
  M.advance(60)
  equal(M.replicateCalls, calls + 1, "full scan after the cooldown")
  equal(Scan.state, nil, "scan finished")
end)

test("closing the auction house in the middle of a scan is harmless", function()
  M.closeAuctionHouse()
  M.advance(900)
  M.openAuctionHouse()
  M.advance(0.8) -- the full scan was requested, no data yet
  equal(Scan.state, "full-wait", "scan state")
  M.closeAuctionHouse()
  M.advance(5)
  equal(Scan.state, nil, "scan state after closing")
  local house = DB:Current()
  check(house.items[2770] and (house.items[2770].q or 0) > 0, "prices were wiped by the aborted scan")
  M.openAuctionHouse()
  M.advance(60)
  equal(Scan.state, nil, "scan state after reopening")
end)

test("holding Shift while opening skips the automatic scan", function()
  M.closeAuctionHouse()
  M.advance(901)
  local calls, browses = M.replicateCalls, M.browseQueries
  M.shift = true
  M.openAuctionHouse()
  M.advance(10)
  M.shift = false
  equal(M.replicateCalls, calls, "full scan although Shift was held")
  equal(M.browseQueries, browses, "quick scan although Shift was held")
end)

----------------------------------------------------------------------------
-- static checks

local function readFile(path)
  local handle = assert(io.open(path, "rb"))
  local data = handle:read("*a")
  handle:close()
  return data
end

local sources = {}
for _, file in ipairs(M.files) do sources[file] = readFile(ADDON_DIR .. "/" .. file) end

test("only functions the Forever client documents are called", function()
  local missing = {}
  for file, source in pairs(sources) do
    for namespace, fn in source:gmatch("(C_%w+)%.(%w+)") do
      local known = false
      for _, name in ipairs(M.api.namespaces[namespace] or {}) do
        if name == fn then known = true break end
      end
      if not known then missing[#missing + 1] = file .. ": " .. namespace .. "." .. fn end
    end
    for enum, field in source:gmatch("Enum%.(%w+)%.(%w+)") do
      if not (M.api.enums[enum] and M.api.enums[enum][field] ~= nil) then
        missing[#missing + 1] = file .. ": Enum." .. enum .. "." .. field
      end
    end
  end
  equal(#missing, 0, "not in the client: " .. table.concat(missing, "; "))
end)

test("both locales are complete and agree on their placeholders", function()
  local en, ko = ns.locales.enUS, ns.locales.koKR
  local problems = {}
  local function placeholders(text)
    local list = {}
    for spec in text:gmatch("%%[%d%.]*[dsf]") do list[#list + 1] = spec:sub(-1) end
    return table.concat(list)
  end
  for key, text in pairs(en) do
    if ko[key] == nil then
      problems[#problems + 1] = "koKR lacks " .. key
    elseif placeholders(text) ~= placeholders(ko[key]) then
      problems[#problems + 1] = "placeholders differ in " .. key
    end
  end
  for key in pairs(ko) do
    if en[key] == nil then problems[#problems + 1] = "enUS lacks " .. key end
  end
  local used = {}
  for _, source in pairs(sources) do
    for key in source:gmatch("L%.([A-Z][A-Z0-9_]+)") do used[key] = true end
    for key in source:gmatch('"([A-Z]+_[A-Z0-9_]+)"') do
      if en[key] then used[key] = true end
    end
  end
  for key in pairs(used) do
    if en[key] == nil then problems[#problems + 1] = "undefined text " .. key end
  end
  for _, faction in ipairs({ "ALLIANCE", "HORDE", "NEUTRAL" }) do used["FACTION_" .. faction] = true end
  for key in pairs(en) do
    if not used[key] then problems[#problems + 1] = "unused text " .. key end
  end
  equal(#problems, 0, table.concat(problems, "; "))
end)

test("media files exist and are textures the client can load", function()
  local function exists(path)
    local handle = io.open(path, "rb")
    if handle then handle:close() return true end
    return false
  end
  local count = 0
  for path in pairs(M.usedMedia) do
    count = count + 1
    local relative = path:gsub("^Interface\\AddOns\\BigAuction\\", ""):gsub("\\", "/")
    local file = ADDON_DIR .. "/" .. relative
    check(exists(file), "missing media file " .. relative)
    if file:find("%.tga$") then
      local data = readFile(file)
      local b = { data:byte(1, 18) }
      equal(b[3], 2, relative .. ": TGA image type (uncompressed true colour)")
      equal(b[17], 32, relative .. ": bits per pixel")
      local width, height = b[13] + b[14] * 256, b[15] + b[16] * 256
      check(width == height and (width == 32 or width == 64 or width == 128), relative .. ": size " .. width .. "x" .. height)
      equal(#data, 18 + width * height * 4, relative .. ": file size")
    end
  end
  check(count >= 20, "media files used: " .. count)
  for _, font in ipairs({ "Regular", "SemiBold", "Bold" }) do
    check(exists(ADDON_DIR .. "/Media/Fonts/Pretendard-" .. font .. ".ttf"), "font missing: " .. font)
  end
  check(exists(ADDON_DIR .. "/Media/Fonts/LICENSE-Pretendard-OFL.txt"), "font license missing")
  check(exists(ADDON_DIR .. "/Media/Icons/LICENSE-Lucide.txt"), "icon license missing")
  check(exists(ADDON_DIR .. "/Media/Textures/logo.tga"), "TOC icon missing")
end)

test("saved variables are plain data and survive a reload", function()
  local seen = {}
  local function plain(value, path)
    local kind = type(value)
    if kind == "table" then
      check(not seen[value], "table saved twice or cyclic at " .. path)
      seen[value] = true
      for key, inner in pairs(value) do
        check(type(key) == "string" or type(key) == "number", "bad key type at " .. path)
        plain(inner, path .. "." .. tostring(key))
      end
    else
      check(kind == "string" or kind == "number" or kind == "boolean", kind .. " cannot be saved at " .. path)
      if kind == "number" then check(value == value and value ~= math.huge and value ~= -math.huge, "bad number at " .. path) end
    end
  end
  plain(BigAuctionDB, "BigAuctionDB")

  local function serialize(value)
    if type(value) ~= "table" then return type(value) == "string" and ("%q"):format(value) or tostring(value) end
    local parts = {}
    for key, inner in pairs(value) do
      parts[#parts + 1] = "[" .. (type(key) == "string" and ("%q"):format(key) or tostring(key)) .. "]=" .. serialize(inner)
    end
    return "{" .. table.concat(parts, ",") .. "}"
  end
  local text = serialize(BigAuctionDB)
  local items = DB:CountItems()
  local spent = Ledger.Data().totals.spent
  BigAuctionDB = assert(loadstring("return " .. text))()
  ns:InitDB()
  ns.DB.realm = nil
  equal(DB:CountItems(), items, "items after the reload")
  equal(Ledger.Data().totals.spent, spent, "ledger after the reload")
  check(DB:Reference(DB:Get(2770)), "history lost in the reload")
  check(#text < 400000, "saved variables are large for this little data: " .. #text)
end)

test("the TOC lists every Lua file and nothing else", function()
  local listed = {}
  for _, file in ipairs(M.files) do listed[file] = true end
  local pipe = io.popen('cd "' .. ADDON_DIR .. '" && find . -name "*.lua" | sed "s|^\\./||"')
  for file in pipe:lines() do
    check(listed[file], file .. " is not in the TOC")
    listed[file] = nil
  end
  pipe:close()
  check(next(listed) == nil, "the TOC lists a missing file: " .. tostring(next(listed)))
  local toc = readFile(ADDON_DIR .. "/BigAuction.toc")
  check(toc:find("## Interface: 16001", 1, true), "Interface version")
  check(toc:find("## Title: BIG AUCTION", 1, true), "title")
  check(toc:find("## SavedVariables: BigAuctionDB", 1, true), "saved variables")
end)

test("no unexpected global is read", function()
  -- globals that are legitimately optional (feature checks) or defined later
  local optional = {
    AuctionHouseFrame = true, MerchantFrame = true, STANDARD_TEXT_FONT = true, BigAuctionDB = true,
    BigAuctionFrame = true, BigAuctionMinimapButton = true, MOCK_ROOT = true,
  }
  local unexpected = {}
  for name in pairs(M.undefinedGlobals) do
    if not optional[name] then unexpected[#unexpected + 1] = name end
  end
  table.sort(unexpected)
  equal(#unexpected, 0, "undefined globals read: " .. table.concat(unexpected, ", "))
end)

----------------------------------------------------------------------------

io.write(("%s: %d passed, %d failed\n"):format(M.locale, passed, #failed))
os.exit(#failed == 0 and 0 or 1)
