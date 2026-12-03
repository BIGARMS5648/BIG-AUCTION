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

test("searches are read as soon as the server answered", function()
  check(AH.open and not AH:IsBusy(), "the auction house is not idle")
  local started, took

  -- the server answers under the key with the item level filled in
  M.levelKeys = true
  local blade
  started = M.time
  AH:Search(C_AuctionHouse.MakeItemKey(15210), function(result) blade, took = result, M.time - started end)
  M.advance(8)
  M.levelKeys = false
  check(blade and #blade.rows > 0, "rows not read under the server's key")
  check(took < 1, "waited for the timeout: " .. took)
  equal(blade.itemKey.itemLevel, 30, "the server's key is kept for the next search")

  -- results that did not change raise no event: read once the answer is in
  M.silentResults = true
  local stone
  started = M.time
  AH:Search(C_AuctionHouse.MakeItemKey(2838), function(result) stone, took = result, M.time - started end)
  M.advance(8)
  check(stone and #stone.rows > 0, "nothing read without the results event")
  equal(stone.commodity, true, "Heavy Stone is a commodity")
  check(took < 1, "waited for the timeout: " .. took)

  -- nothing listed and no event: taken as empty well before the timeout
  local none
  started = M.time
  AH:Search(C_AuctionHouse.MakeItemKey(424242), function(result) none, took = result, M.time - started end)
  M.advance(8)
  M.silentResults = false
  check(none and #none.rows == 0, "an empty answer was not read")
  check(took < 3, "waited for the timeout: " .. took)
end)

test("only the ten best deals are checked ahead, the first round reports its time", function()
  local prefix = L.MSG_VERIFY_DONE:match("^[^%%]*")
  local reports = 0
  for _, text in ipairs(M.chat) do
    if text:find(prefix, 1, true) then reports = reports + 1 end
  end
  equal(reports, 1, "reports of the automatic checks since the auction house opened")

  local savedList, savedVerify = Deals.list, Buy.Verify
  local list, picked = {}, {}
  for i = 1, 15 do list[i] = { kind = "flip", profit = i * 100, itemID = 2770, key = 2770 } end
  Deals.list = list
  Buy.Verify = function(_, deal) picked[#picked + 1] = deal.profit end
  local ok, err = pcall(Buy.VerifyTop, Buy)
  Deals.list, Buy.Verify = savedList, savedVerify
  check(ok, tostring(err))
  equal(#picked, 10, "deals checked ahead")
  equal(picked[1], 1500, "the most profitable one first")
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
  -- every tab of the settings page
  local toggled = 0
  for _, tab in ipairs({ L.SET_TAB_DEALS, L.SET_TAB_AUTO, L.SET_TAB_LOOK }) do
    local chip = M.findButton(frame, tab)
    check(chip, "settings tab missing: " .. tab)
    M.click(chip)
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
  end
  check(toggled >= 14, "switches found: " .. toggled)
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
-- 1. sales speed

local Velocity, Watch, Mine, Market, Guard, Mail, Craft, Farm =
  ns.Velocity, ns.Watch, ns.Mine, ns.Market, ns.Guard, ns.Mail, ns.Craft, ns.Farm

test("Velocity: sold units between two scans", function()
  local function sig(list)
    local out = {}
    for _, a in ipairs(list) do Velocity.Add(out, a[1], a[2], a[3]) end
    return out
  end
  local gap = 20 * 60
  -- two of five sold (long time left: could not have expired)
  equal(Velocity.Sold(sig({ { 100, 1, 3 }, { 100, 1, 3 }, { 100, 1, 3 }, { 100, 1, 3 }, { 100, 1, 3 } }),
    sig({ { 100, 1, 3 }, { 100, 1, 3 }, { 100, 1, 3 } }), gap), 2, "plain sales")
  -- a short auction that vanished may have expired: not counted
  equal(Velocity.Sold(sig({ { 100, 1, 0 }, { 100, 1, 3 } }), sig({ { 100, 1, 3 } }), gap), 0, "expired")
  -- an undercut repost (same stack, lower price) is not a sale
  equal(Velocity.Sold(sig({ { 100, 20, 3 } }), sig({ { 95, 20, 3 } }), gap), 0, "repost")
  -- a commodity stack that shrank at the same price sold the difference
  equal(Velocity.Sold(sig({ { 100, 20, 3 } }), sig({ { 100, 15, 3 } }), gap), 5, "partial")
  -- an item that is gone entirely
  equal(Velocity.Sold(sig({ { 300, 2, 2 }, { 300, 2, 3 } }), {}, gap), 4, "sold out")
  -- encoding survives the round trip
  local original = sig({ { 100, 1, 3 }, { 100, 1, 3 }, { 250, 5, 1 } })
  local decoded = Velocity.Decode(Velocity.Encode(original))
  equal(decoded["100:1:3"], 2, "decoded count")
  equal(decoded["250:5:1"], 1, "decoded single")
  equal(Velocity.PerDay({ ss = 6, so = 3600 }), 144, "rate")
  check(Velocity.PerDay({ ss = 6, so = 600 }) == nil, "too little observation")
end)

test("full scans 20 minutes apart measure how fast an item sells", function()
  M.addItem(4306, { name = "Silk Cloth", quality = 1, classID = 7, sellPrice = 150, commodity = false })
  local silk = {}
  for i = 1, 30 do silk[i] = M.addAuction(4306, 1, 1 * G + i) end
  M.closeAuctionHouse()
  M.advance(901)
  M.openAuctionHouse()
  M.advance(60)
  check(DB:Current().sig, "the scan's signature was not kept")
  for round = 1, 3 do
    -- two sell, one short auction expires, one is reposted cheaper
    for _ = 1, 2 do
      local victim = table.remove(silk)
      for i, auction in ipairs(M.auctions) do
        if auction == victim then table.remove(M.auctions, i) break end
      end
    end
    M.advance(1200)
    check(Scan:StartFull(), "full scan refused in round " .. round)
    M.advance(60)
    equal(Scan.state, nil, "scan state in round " .. round)
  end
  local rec = DB:Get(4306)
  local perDay = Velocity.PerDay(rec)
  check(perDay, "no sales rate after an hour of scans (observed " .. tostring(rec.so) .. ")")
  -- two sales per round, rounds 21 minutes apart (20 minutes plus the scan)
  local expected = 2 / 1260 * 86400
  check(math.abs(perDay - expected) < 3, ("sales per day: %.1f, expected %.1f"):format(perDay, expected))
  -- shown in the tooltip
  GameTooltip:SetOwner(UIParent, "ANCHOR_RIGHT")
  M.tooltipPostCalls[1](GameTooltip, { id = 4306 })
  local found = false
  for _, line in ipairs(GameTooltip.lines) do
    if line[1] == L.TT_SPEED then found = true end
  end
  check(found, "the tooltip has no sales line")
end)

test("deals that would take more than a week to sell are hidden", function()
  local result = { units = 10, conf = 3 }
  check(Deals.ApplyDemand({ units = 10, conf = 3 }, 1, { hideSlow = true }) == nil, "10 units at 1 a day")
  local kept = Deals.ApplyDemand({ units = 10, conf = 2 }, 20, { hideSlow = true })
  equal(kept.conf, 3, "fast sellers gain confidence")
  local slow = Deals.ApplyDemand({ units = 10, conf = 3 }, 2, { hideSlow = true })
  equal(slow.conf, 2, "5 days to sell costs confidence")
  check(Deals.ApplyDemand(result, nil, { hideSlow = true }) == result, "unknown demand changes nothing")
end)

----------------------------------------------------------------------------
-- 4. watch list

test("prices typed in chat are understood", function()
  equal(Util.ParseMoney("12"), 120000, "plain gold")
  equal(Util.ParseMoney("1.5"), 15000, "decimal gold")
  equal(Util.ParseMoney("12g 50s"), 125000, "gold and silver")
  equal(Util.ParseMoney("50s"), 5000, "silver")
  equal(Util.ParseMoney("1g20s5c"), 12005, "all coins")
  equal(Util.ParseMoney("3골 20실"), 32000, "Korean units")
  equal(Util.ParseMoney("7골드"), 70000, "Korean gold word")
  check(Util.ParseMoney("abc") == nil, "not a price")
  check(Util.ParseMoney("12x") == nil, "junk after a number")
end)

test("a watched item listed below its target raises an alert", function()
  -- Kingsblood sells from 80s up
  local link = M.itemLink(3356)
  local chatBefore = #M.chat
  SlashCmdList.BIGAUCTION("관심 " .. link .. " 70s")
  local entry = Watch:Get(3356)
  check(entry and entry.target == 7000, "watch entry not added")
  check(#M.chat > chatBefore, "no confirmation in chat")
  -- nothing below 45s yet
  local alerts = 0
  ns:Listen("ALERT", function(info) if info.kind == "watch" then alerts = alerts + 1 end end)
  Scan:StartQuick()
  M.advance(30)
  equal(alerts, 0, "alert without a cheap listing")
  -- someone lists two at 65s
  M.addAuction(3356, 2, 65 * S)
  Scan:StartQuick()
  local banner = false
  for _ = 1, 300 do
    M.advance(0.1)
    if #ns.Toast.shown > 0 then banner = true end
  end
  equal(alerts, 1, "alerts after the cheap listing")
  check(banner, "no banner on screen")
  check(#ns.Toast.shown == 0, "the banner did not go away by itself")
  -- the same price does not alert again
  Scan:StartQuick()
  M.advance(30)
  equal(alerts, 1, "repeated alert")
  -- the market page shows it as reached
  ns.Main:Show("market")
  M.click(M.findButton(frame, L.TAB_WATCH:format(1)))
  M.advance(1)
  check(M.findText(frame, L.WATCH_HIT), "watch list does not show the hit")
  -- the target can be changed in the list
  local input
  M.walk(ns.Main.pages.market.ui.watch, function(object)
    if object.objectType == "EditBox" and object:IsVisible() then input = object end
  end)
  check(input, "target input missing")
  input:SetFocus()
  input:SetText("30s")
  runScript(input, "OnEnterPressed")
  equal(Watch:Get(3356).target, 3000, "target after editing")
  SlashCmdList.BIGAUCTION("watch 3356 remove")
  check(Watch:Get(3356) == nil, "removal by command")
  -- the star in the deal details adds and removes
  ns.Main:Show("deals")
  M.advance(1)
  local deal = Deals.list[1]
  check(deal, "no deal to star")
  ns.Main.pages.deals.ui.table:Select(deal)
  M.advance(2)
  M.click(ns.Main.pages.deals.ui.detail.body.watch)
  check(Watch:Get(deal.key), "the star did not add the item")
  M.click(ns.Main.pages.deals.ui.detail.body.watch)
  check(Watch:Get(deal.key) == nil, "the star did not remove the item")
  ns.Toast:HideAll()
end)

----------------------------------------------------------------------------
-- 10. market movers

test("market movers compare today with the week before", function()
  local move = Market.Movement({ { day = 1, mv = 100 }, { day = 2, mv = 110 }, { day = 3, mv = 90 }, { day = 4, mv = 200 } })
  equal(move.before, 100, "median of the days before")
  equal(move.change, 100, "percent change")
  check(Market.Movement({ { day = 4, mv = 200 } }) == nil, "one day is not enough")

  local house = DB:Current()
  local now = Util.Now()
  for day = 3, 1, -1 do
    DB:Observe(house, 2770, { ts = now - day * Util.DAY, mv = 25 * S, mn = 24 * S, q = 50, n = 5 })
    DB:Observe(house, 2589, { ts = now - day * Util.DAY, mv = 2 * G, mn = 2 * G, q = 50, n = 5 })
  end
  -- bring today's numbers in again so the records carry today's day
  Scan:StartQuick()
  M.advance(30)
  M.closeAuctionHouse()
  M.advance(901)
  M.openAuctionHouse()
  M.advance(60)
  local up, down = Market:Movers()
  local rose, fell
  for _, m in ipairs(up) do if m.key == 2770 then rose = m end end
  for _, m in ipairs(down) do if m.key == 2589 then fell = m end end
  check(rose and rose.change > 50, "copper ore should have risen")
  check(fell and fell.change < -40, "linen should have fallen")
  ns.Main:Show("market")
  M.click(M.findButton(frame, L.TAB_RISERS))
  M.advance(1)
  check(M.findText(frame, "Copper Ore"), "risers list misses copper ore")
  -- right-click adds to the watch list
  local row = M.findButton(frame, "Copper Ore")
  M.click(row, "RightButton")
  check(Watch:Get(2770), "right-click did not add to the watch list")
  Watch:Remove(2770)
end)

----------------------------------------------------------------------------
-- 2. my auctions

test("my auctions: undercuts are found and an auction can be cancelled", function()
  -- the linen we posted earlier is still up; someone goes below it
  local mineLinen
  for _, owned in ipairs(M.owned) do
    if owned.itemKey.itemID == 2589 and owned.status == 0 then mineLinen = owned end
  end
  check(mineLinen, "no linen auction of ours")
  ns.Main:Show("mine")
  M.advance(5)
  check(#Mine.auctions >= 1, "owned auctions not read")
  local alerts = 0
  ns:Listen("ALERT", function(info) if info.kind == "undercut" then alerts = alerts + 1 end end)
  M.addAuction(2589, 5, mineLinen.buyoutAmount - 50)
  Scan:StartQuick()
  M.advance(30)
  equal(alerts, 1, "undercut alerts from the quick scan")
  -- the live check confirms it with the exact price
  M.click(M.findButton(frame, L.BTN_CHECK_COMPETITION))
  M.advance(10)
  local entry
  for _, a in ipairs(Mine.auctions) do
    if a.id == mineLinen.auctionID then entry = a end
  end
  check(entry, "our linen auction is not listed")
  equal(entry.status, "undercut", "status")
  equal(entry.competitor, mineLinen.buyoutAmount - 50, "competitor price")
  equal(entry.suggest, mineLinen.buyoutAmount - 51, "suggested price")
  check(M.findText(frame, L.MINE_UNDERCUT), "the page does not show the undercut")
  -- cancel it: one click, the item comes back by mail
  local cancel
  for _, row in ipairs(ns.Main.pages.mine.ui.table.rows) do
    if row.item == entry then
      M.walk(row, function(object)
        if object ~= row and object.objectType == "Button" and object.scripts.OnClick then cancel = object end
      end)
    end
  end
  check(cancel, "cancel button missing")
  local ok = pcall(Mine.Cancel, Mine, entry)
  check(not ok, "cancelling worked without a click")
  M.click(cancel)
  M.advance(3)
  equal(M.cancelled, 1, "auctions cancelled")
  local mailed = false
  for _, mail in ipairs(M.inbox) do
    if mail.subject:find("Linen Cloth", 1, true) then mailed = true end
  end
  check(mailed, "the cancelled item did not come back by mail")
  ns.Toast:HideAll()
end)

----------------------------------------------------------------------------
-- 5. mail

test("auction mail is collected in one go, other mail is left alone", function()
  -- a sale of an auction posted with BIG AUCTION, booked from its mail
  M.bags[1][1] = { itemID = 9801, count = 1, bonus = "12721" }
  M.fireEvent("BAG_UPDATE_DELAYED")
  ns.Main:Show("resell")
  M.advance(10)
  local row = M.findButton(frame, "Superior Cloak of the Test")
  local post
  M.walk(row, function(object)
    if object.objectType == "Button" and object ~= row and object.scripts.OnClick then post = object end
  end)
  M.click(post)
  M.advance(2)
  local cloakAuction
  for id, entry in pairs(Ledger.Data().posted) do
    if entry.key == "9801:12721" then cloakAuction = id end
  end
  check(cloakAuction, "the cloak post is not tracked")
  M.sellOwned(cloakAuction, true)
  local earnedBefore = Ledger.Data().totals.earned

  M.addMail({ subject = "Auction won: Heavy Stone", items = { { itemID = 2838, count = 4 } }, invoice = { type = "buyer", itemName = "Heavy Stone" } })
  M.addMail({ sender = "Friend", subject = "hello", items = { { itemID = 2589, count = 1 } } })
  M.addMail({ sender = "Seller", subject = "COD", cod = 500, items = { { itemID = 2589, count = 2 } } })
  M.closeAuctionHouse()
  M.openMail()
  M.advance(1)
  local mails = Mail:Count()
  equal(mails, 3, "auction mails to collect (cancelled linen, cloak gold, won stones)")
  local button = M.findButton(MailFrame, L.MAIL_BUTTON:format(3, ""):sub(1, 10))
  check(button, "mailbox button missing")
  local moneyBefore = M.money
  M.click(button)
  M.advance(6)
  equal(Mail:Count(), 0, "auction mail left")
  equal(#M.inbox, 2, "mails left (player and COD)")
  check(M.money > moneyBefore, "the sale gold was not taken")
  local totals = Ledger.Data().totals
  check(totals.earned > earnedBefore, "the cloak sale was not booked from its mail")
  check(Ledger.Data().posted[cloakAuction] == nil, "the booked post is still tracked")
  -- the owned-list path must not book it again
  M.fireEvent("OWNED_AUCTIONS_UPDATED")
  equal(Ledger.Data().totals.earned, totals.earned, "booked twice")
  M.closeMail()
  M.openAuctionHouse()
  M.advance(60)
end)

----------------------------------------------------------------------------
-- 6. crafting

test("crafting profit from recorded recipes", function()
  M.addItem(2835, { name = "Rough Stone", quality = 1, classID = 7, sellPrice = 2, commodity = true })
  M.addItem(2862, { name = "Rough Sharpening Stone", quality = 1, classID = 0, sellPrice = 2, commodity = true })
  M.addItem(2880, { name = "Weak Flux", quality = 1, classID = 7, sellPrice = 25, commodity = true })
  -- the blade from linen and a flux a merchant sells; a whetstone from a stone nobody sells
  M.profession = {
    name = "Blacksmithing",
    recipes = {
      [2738] = { output = 15210, reagents = { { 2589, 4 }, { 2880, 1 } } },
      [2660] = { output = 2862, reagents = { { 2835, 1 } } },
      [9999] = { output = 4446, learned = false, source = "|cffffd200Vendor:|r Weaponsmith", reagents = { { 2589, 1 } } },
    },
  }
  M.merchant = { { itemID = 2880, price = 100, stack = 1 } }
  MerchantFrame:Show()
  M.fireEvent("MERCHANT_SHOW")
  equal(ns.db.vendorBuy[2880], 100, "merchant price recorded")
  M.fireEvent("MERCHANT_CLOSED")
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(1)
  local list = Craft:List("Blacksmithing")
  equal(#list, 2, "learned recipes recorded")
  -- a filtered window shows fewer recipes: what was recorded stays
  local hidden = M.profession.recipes[2660]
  M.profession.recipes[2660] = nil
  M.fireEvent("TRADE_SKILL_LIST_UPDATE")
  M.advance(1)
  equal(#Craft:List("Blacksmithing"), 2, "recipes after a filtered window")
  M.profession.recipes[2660] = hidden
  list = Craft:List("Blacksmithing")
  local blade, whetstone
  for _, r in ipairs(list) do
    if r.output == 15210 then blade = r end
    if r.output == 2862 then whetstone = r end
  end
  check(blade and whetstone, "recipes missing")
  local linen = Craft.ReagentCost(2589)
  equal(blade.cost, linen * 4 + 100, "blade reagent cost (optional reagent left out)")
  equal(blade.missing, 0, "every blade reagent has a price")
  local price = Craft.ProductPrice(15210)
  equal(blade.revenue, math.floor(price * 0.95), "blade revenue after the cut")
  equal(blade.profit, blade.revenue - blade.cost, "blade profit")
  equal(whetstone.missing, 1, "the rough stone has no price")
  check(whetstone.profit == nil, "no profit without all prices")
  ns.Main:Show("craft")
  M.advance(1)
  check(M.findText(frame, "Raider's Blade"), "crafting page misses the blade")
  check(M.findText(frame, "Blacksmithing"), "profession tab missing")
  M.hover(M.findButton(frame, "Raider's Blade"))
  M.click(M.findButton(frame, L.CRAFT_PROFITABLE_ONLY))
  M.advance(1)
  check(not M.findText(frame, "Rough Sharpening Stone"), "an unpriced recipe passed the profitable filter")
  M.click(M.findButton(frame, L.CRAFT_PROFITABLE_ONLY))
end)

test("unlearned recipes: read behind the hidden filter, priced with their recipe item", function()
  -- the recipe item is on the auction house
  M.addItem(4448, { name = "Plans: Blackvenom Blade", quality = 2, classID = 9, sellPrice = 50 * S })
  M.addAuction(4448, 1, 12 * G)
  Scan:StartQuick()
  M.advance(30)
  local updates = M.tradeSkillUpdates or 0
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(10)
  -- the filter went back off, and reading did not set off a loop of list updates
  equal(M.showUnlearned, false, "the unlearned filter was left on")
  check((M.tradeSkillUpdates or 0) - updates <= 2, "list updates after one open: " .. ((M.tradeSkillUpdates or 0) - updates))
  equal(Craft:Counts("Blacksmithing"), 2, "learned recipes")
  local _, unlearned = Craft:Counts("Blacksmithing")
  equal(unlearned, 1, "unlearned recipes")
  local list = Craft:List("Blacksmithing", nil, "unlearned")
  equal(#list, 1, "unlearned list")
  local r = list[1]
  equal(r.output, 4446, "unlearned product")
  check(r.learned == false, "flagged as not learned")
  equal(r.recipePrice, 12 * G, "recipe item price")
  check(r.profit and r.profit > 0, "profit of the unlearned recipe")
  equal(r.payback, math.ceil(12 * G / r.profit), "crafts to pay off the recipe")
  equal(r.source, "Vendor: Weaponsmith", "where it is learned, without colour codes")
  -- the page shows them on their own tab
  ns.Main:Show("craft")
  M.advance(1)
  M.click(M.findButton(frame, L.CRAFT_UNLEARNED:format(1)))
  M.advance(1)
  check(M.findText(frame, "Blackvenom Blade"), "unlearned recipe missing on its tab")
  check(M.findText(frame, L.CRAFT_UNLEARNED_TAG), "not-learned tag missing")
  M.hover(M.findButton(frame, "Blackvenom Blade"))
  -- learning it moves it to the learned tab
  M.profession.recipes[9999].learned = true
  M.fireEvent("TRADE_SKILL_LIST_UPDATE")
  M.advance(2)
  local learned, left = Craft:Counts("Blacksmithing")
  equal(learned, 3, "learned after learning")
  equal(left, 0, "unlearned after learning")
  M.profession.recipes[9999].learned = false
  M.click(M.findButton(frame, L.CRAFT_LEARNED:format(3)))
end)

test("no refresh loop: a forgetful item cache and late profession updates", function()
  ns.Main:Show("craft")
  M.click(ns.Main.pages.craft.ui.which.chips[2])
  M.advance(2)
  -- forty more recipe items on the auction house, none of them cached yet
  for id = 90000, 90039 do
    M.addItem(id, { name = "Plans: Thing " .. id, quality = 2, classID = 9, sellPrice = 100, cached = false })
    M.addAuction(id, 1, 3 * G + id % 7)
  end
  -- every recipe-class item and product the page names keeps falling out of the cache
  M.evict = {}
  for id, item in pairs(M.items) do
    if item.classID == 9 or id == 4446 then
      M.evict[id] = true
      item.cached = false
    end
  end
  local builds = 0
  local list = Craft.List
  Craft.List = function(...)
    builds = builds + 1
    return list(...)
  end
  -- live watch: a quick scan finishes; the first look at new items asks the
  -- client once for each (vendor prices); what must not happen is asking again
  -- and again while the cache keeps dropping them
  Scan:StartQuick()
  M.advance(5)
  local requests = M.loadRequests or 0
  builds = 0
  M.advance(30)
  Craft.List = list
  check(builds <= 4, "the crafting page rebuilt " .. builds .. " times in 30 seconds")
  check((M.loadRequests or 0) - requests <= 6, "item loads requested: " .. ((M.loadRequests or 0) - requests))
  -- the recipe items still count: their names came from the scan
  check(Craft.RecipeItems()["Thing 90005"], "a recipe item named by the scan is missing")
  M.evict = nil
  for _, item in pairs(M.items) do item.cached = true end

  -- the profession window: list updates keep coming after the filter is touched
  M.lateListUpdates = true
  local toggles = M.unlearnedToggles or 0
  local records = 0
  local record = Craft.Record
  Craft.Record = function(...)
    records = records + 1
    return record(...)
  end
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(30)
  Craft.Record = record
  M.lateListUpdates = false
  equal((M.unlearnedToggles or 0) - toggles, 1, "times the unlearned filter was switched on for one open window")
  check(records <= 3, "recipes read " .. records .. " times for one open window")
  M.click(ns.Main.pages.craft.ui.which.chips[1])
end)

test("unlearned recipes stay out when the setting is off or the game hides them", function()
  M.profession = {
    name = "Tailoring",
    recipes = {
      [3914] = { output = 2589, reagents = { { 2589, 2 } } },
      [3915] = { output = 4306, learned = false, reagents = { { 2589, 3 } } },
    },
  }
  ns:Set("craftUnlearned", false)
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(3)
  local learned, unlearned = Craft:Counts("Tailoring")
  equal(learned, 1, "learned with the setting off")
  equal(unlearned, 0, "unlearned with the setting off")
  equal(M.showUnlearned, false, "the filter was touched with the setting off")
  ns:Set("craftUnlearned", true)
  -- a game that does not hand out unlearned recipes: nothing breaks
  M.serverSendsUnlearned = false
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(3)
  learned, unlearned = Craft:Counts("Tailoring")
  equal(unlearned, 0, "unlearned when the game hides them")
  M.serverSendsUnlearned = true
end)

test("where an unlearned recipe is taught: trainers and merchants visited", function()
  local Craft, Teach = ns.Craft, ns.Teach
  M.addItem(990662, { name = "Elixir of Giant Growth", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(990824, { name = "Shadow Oil", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(990825, { name = "Mystery Tonic", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(990068, { name = "Recipe: Shadow Oil", quality = 1, classID = 9, sellPrice = 400 })
  -- no game source text on Forever, and recipes the built-in data does not know
  M.profession = {
    name = "Alchemy",
    recipes = {
      [990001] = { name = "Elixir of Giant Growth", output = 990662, learned = false, reagents = { { 2589, 1 } } },
      [990002] = { name = "Shadow Oil", output = 990824, learned = false, reagents = { { 2589, 2 } } },
      [990003] = { name = "Mystery Tonic", output = 990825, learned = false, reagents = { { 2589, 3 } } },
    },
  }
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(3)
  local updates = 0
  ns:Listen("TEACH_UPDATED", function() updates = updates + 1 end)
  local function byName(list, name)
    for _, r in ipairs(list) do
      if r.name == name then return r end
    end
  end
  local list = Craft:List("Alchemy", nil, "unlearned")
  equal(#list, 3, "unlearned alchemy recipes")
  local tonic = byName(list, "Mystery Tonic")
  check(tonic and #tonic.where.trainers == 0 and not tonic.where.notAtTrainers, "nothing known before any visit")

  -- the page says so on hover
  ns.Main:Show("craft")
  M.advance(1)
  local tabs = ns.Main.pages.craft.ui
  M.click(M.findButton(frame, "Alchemy"))
  M.click(tabs.which.chips[2])
  M.advance(1)
  local function hoverLines(name)
    local button = M.findButton(frame, name)
    check(button, "row missing: " .. name)
    M.hover(button)
    local texts = {}
    for _, line in ipairs(GameTooltip.lines or {}) do texts[#texts + 1] = table.concat(line, " | ") end
    return table.concat(texts, "\n")
  end
  check(hoverLines("Mystery Tonic"):find(L.CRAFT_WHERE_UNKNOWN, 1, true), "the unknown hint is missing")

  -- a class trainer teaches nothing worth noting
  M.npcName = "Wu Shen"
  M.trainer = { kind = "General", services = { { name = "Battle Shout", cost = 100 } } }
  M.fireEvent("TRAINER_SHOW")
  M.advance(1)
  check(next(Teach.Data().trainers) == nil, "a class trainer was recorded")

  -- the alchemy trainer: the rank-up step and known recipes are left out
  M.npcName = "Kylanna"
  M.subZone = "Trade District"
  M.position = { 0.5512, 0.4321 }
  M.trainer = {
    kind = "Tradeskills", skill = "Alchemy", step = 1,
    services = {
      { name = "Journeyman Alchemy", cost = 5000, rank = 50 },
      { name = "Elixir of Giant Growth", type = "unavailable", cost = 9000, rank = 90 },
      { name = "Minor Healing Potion", type = "used", cost = 10 },
    },
  }
  M.fireEvent("TRAINER_SHOW")
  M.advance(1)
  local trainers = Teach.Data().trainers
  check(trainers["Journeyman Alchemy"] == nil, "the rank-up step was recorded as a recipe")
  local places = trainers["Elixir of Giant Growth"]
  local kylanna = places and places["Kylanna@Elwynn Forest - Trade District"]
  check(kylanna, "the trainer's recipe was not recorded")
  equal(kylanna.npc, "Kylanna", "trainer name")
  equal(kylanna.cost, 9000, "training cost")
  equal(kylanna.skill, "Alchemy", "required profession")
  equal(kylanna.rank, 90, "required skill")
  equal(kylanna.x, 55.1, "map x")
  equal(kylanna.y, 43.2, "map y")
  check(Teach.Data().visited.Alchemy, "the full trainer list was not noted")
  equal(updates, 1, "updates after one trainer visit")
  -- the trainer window updating again changes nothing
  M.fireEvent("TRAINER_UPDATE")
  M.advance(1)
  equal(updates, 1, "a trainer update with nothing new redrew the page")

  -- a trainer of the other faction teaches nobody here
  M.npcName = "Gharash"
  M.npcFaction = "Horde"
  M.subZone = nil
  M.position = nil
  M.fireEvent("TRAINER_SHOW")
  M.advance(1)
  M.npcFaction = "Alliance"
  M.trainer = nil

  -- a merchant selling the recipe item
  M.npcName = "Ulthir"
  M.merchant = { { itemID = 990068, price = 4000, stack = 1, available = 2 }, { itemID = 2880, price = 100, stack = 1 } }
  MerchantFrame:Show()
  M.fireEvent("MERCHANT_SHOW")
  M.fireEvent("MERCHANT_CLOSED")
  MerchantFrame:Hide()
  M.npcName = nil
  local sellers = Teach.Data().vendors["Shadow Oil"]
  local ulthir = sellers and sellers["Ulthir@Elwynn Forest"]
  check(ulthir, "the recipe merchant was not recorded")
  equal(ulthir.price, 4000, "recipe price at the merchant")
  check(ulthir.limited, "limited stock")
  equal(ns.db.recipeNames[990068], "Recipe: Shadow Oil", "the recipe item name was noted")

  list = Craft:List("Alchemy", nil, "unlearned")
  local growth, oil = byName(list, "Elixir of Giant Growth"), byName(list, "Shadow Oil")
  tonic = byName(list, "Mystery Tonic")
  equal(#growth.where.trainers, 1, "trainers teaching the elixir (the Horde one left out)")
  equal(growth.where.trainers[1].npc, "Kylanna", "who teaches the elixir")
  equal(#oil.where.vendors, 1, "merchants selling the oil recipe")
  equal(oil.where.vendors[1].npc, "Ulthir", "who sells the oil recipe")
  check(tonic.where.notAtTrainers, "a recipe the visited trainer lacks")

  -- the tooltips tell
  M.advance(2)
  local text = hoverLines("Elixir of Giant Growth")
  check(text:find(L.CRAFT_WHERE, 1, true), "where-to-learn header missing")
  check(text:find("Kylanna", 1, true), "trainer missing from the tooltip")
  check(text:find(L.CRAFT_CONFIRMED, 1, true), "a visited trainer is not marked as seen")
  check(not text:find(L.CRAFT_DATA_NOTE, 1, true), "the built-in note on a recipe it does not know")
  check(text:find("Elwynn Forest - Trade District (55.1, 43.2)", 1, true), "trainer place missing")
  check(text:find(L.CRAFT_NEEDS_SKILL:format("Alchemy", 90), 1, true), "required skill missing")
  check(not text:find("Gharash", 1, true), "the other faction's trainer is shown")
  text = hoverLines("Shadow Oil")
  check(text:find(L.CRAFT_SRC_VENDOR, 1, true) and text:find("Ulthir", 1, true), "merchant missing from the tooltip")
  check(text:find(L.CRAFT_LIMITED, 1, true), "limited stock missing")
  text = hoverLines("Mystery Tonic")
  check(text:find(L.CRAFT_NOT_AT_TRAINER, 1, true), "not-at-trainers hint missing")
  check(M.findText(frame, L.CRAFT_AT_TRAINER), "trainer tag missing from the row")
  check(M.findText(frame, L.CRAFT_AT_VENDOR), "merchant tag missing from the row")
  M.click(tabs.which.chips[1])
end)

test("built-in data: who teaches a recipe, without visiting anyone", function()
  local Craft, Teach = ns.Craft, ns.Teach
  -- names come in the client's language
  local korean = GetLocale() == "koKR"
  local function name(en, ko) return korean and ko or en end
  local mallory, bliztik = name("Alchemist Mallory", "연금술사 말로리"), name("Bliztik", "블리즈틱")
  local ghoul, hearts = name("Slavering Ghoul", "걸신들린 구울"), name("Wild Hearts", "늑대의 심장")
  Teach.Data().trainers, Teach.Data().vendors, Teach.Data().visited = {}, {}, {}
  M.addItem(3383, { name = "Elixir of Wisdom", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(3824, { name = "Shadow Oil", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(4596, { name = "Discolored Healing Potion", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(9088, { name = "Gift of Arthas", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(2459, { name = "Swiftness Potion", quality = 1, classID = 0, sellPrice = 20 })
  M.addItem(6068, { name = "Recipe: Shadow Oil", quality = 1, classID = 9, sellPrice = 375 })
  M.areas = { [12] = "Elwynn Forest", [1519] = "Stormwind City" }
  M.profession = {
    name = "Alchemy",
    recipes = {
      -- taught by trainers
      [3171] = { name = "Elixir of Wisdom", output = 3383, learned = false, reagents = { { 2589, 1 } } },
      -- sold by two merchants
      [3449] = { name = "Shadow Oil", output = 3824, learned = false, reagents = { { 2589, 1 } } },
      -- a quest reward
      [4508] = { name = "Discolored Healing Potion", output = 4596, learned = false, reagents = { { 2589, 1 } } },
      -- dropped by two mobs
      [11466] = { name = "Gift of Arthas", output = 9088, learned = false, reagents = { { 2589, 1 } } },
      -- a world drop, under a recipe ID Forever changed: found by its product
      [990335] = { name = "Swiftness Potion", output = 2459, learned = false, reagents = { { 2589, 1 } } },
    },
  }
  -- the recipe item is on the auction house: priced by its ID
  M.addAuction(6068, 1, 7 * G)
  Scan:StartQuick()
  M.advance(30)
  M.fireEvent("TRADE_SKILL_SHOW")
  M.advance(3)
  local byRecipe = {}
  for _, r in ipairs(Craft:List("Alchemy", nil, "unlearned")) do byRecipe[r.recipeID] = r end

  local wisdom = byRecipe[3171].data
  check(wisdom, "no built-in data for a trainer recipe")
  equal(wisdom.rank, 90, "skill to learn it")
  equal(wisdom.cost, 450, "training cost")
  check(#wisdom.trainers >= 5, "Alliance trainers: " .. #wisdom.trainers)
  -- where the player is comes first (Elwynn Forest), Horde trainers are left out
  equal(wisdom.trainers[1].npc, mallory, "nearest trainer")
  equal(wisdom.trainers[1].zone, "Elwynn Forest", "the trainer's zone, as the client names it")
  equal(wisdom.trainers[1].x, 39.8, "trainer x")
  for _, place in ipairs(wisdom.trainers) do
    check(place.npc ~= name("Yelmak", "옐마크"), "a Horde trainer is offered to an Alliance player")
  end
  check(({ [1519] = true, [1537] = true, [1657] = true })[wisdom.trainers[2].area], "a capital next")

  local oil = byRecipe[3449]
  equal(#oil.data.vendors, 1, "merchants of the shadow oil recipe for the Alliance (a goblin, not the Horde one)")
  equal(oil.data.vendors[1].npc, bliztik, "recipe merchant")
  equal(oil.data.vendors[1].price, 1500, "recipe price at the merchant")
  check(oil.data.vendors[1].limited, "limited stock")
  equal(oil.recipeItem, 6068, "recipe item found by its ID")
  equal(oil.recipePrice, 7 * G, "recipe item price at the house")

  local quest = byRecipe[4508].data
  equal(#quest.quests, 1, "quests rewarding it")
  equal(quest.quests[1].title, hearts, "quest title")
  local arthas = byRecipe[11466].data
  equal(arthas.dropCount, 2, "mobs dropping it")
  equal(arthas.drops[1].npc, ghoul, "most likely mob first")
  local swift = byRecipe[990335].data
  check(swift and swift.dropCount > 12, "a world drop found through its product")

  -- the page tells, with no trainer or merchant visited
  ns.Main:Show("craft")
  M.advance(1)
  local tabs = ns.Main.pages.craft.ui
  M.click(M.findButton(frame, "Alchemy"))
  M.click(tabs.which.chips[2])
  M.advance(1)
  local function hoverLines(name)
    local button = M.findButton(frame, name)
    check(button, "row missing: " .. name)
    M.hover(button)
    local texts = {}
    for _, line in ipairs(GameTooltip.lines or {}) do texts[#texts + 1] = table.concat(line, " | ") end
    return table.concat(texts, "\n")
  end
  local text = hoverLines("Elixir of Wisdom")
  check(text:find(L.CRAFT_SRC_TRAINER, 1, true), "trainer heading missing")
  check(text:find(L.CRAFT_NEEDS_SKILL:format("Alchemy", 90), 1, true), "required skill missing")
  check(text:find(mallory, 1, true), "nearest trainer missing")
  check(text:find("Elwynn Forest (39.8, 48.2)", 1, true), "trainer place missing")
  check(text:find(L.CRAFT_MORE_PLACES:format(#wisdom.trainers - 3), 1, true), "count of more trainers missing")
  check(text:find(L.CRAFT_DATA_NOTE, 1, true), "the note on built-in data is missing")
  check(not text:find(L.CRAFT_WHERE_UNKNOWN, 1, true), "says unknown although the data knows")
  text = hoverLines("Shadow Oil")
  check(text:find(bliztik, 1, true) and text:find(L.CRAFT_LIMITED, 1, true), "recipe merchant missing")
  text = hoverLines("Discolored Healing Potion")
  check(text:find(L.CRAFT_SRC_QUEST, 1, true) and text:find(hearts, 1, true), "quest missing")
  text = hoverLines("Gift of Arthas")
  check(text:find(L.CRAFT_SRC_DROP, 1, true) and text:find(ghoul, 1, true), "drop missing")
  text = hoverLines("Swiftness Potion")
  check(text:find(L.CRAFT_SRC_WORLD_DROP:format(byRecipe[990335].data.dropCount), 1, true), "world drop missing")
  check(M.findText(frame, L.CRAFT_AT_QUEST), "quest tag missing from the row")
  check(M.findText(frame, L.CRAFT_AT_DROP), "drop tag missing from the row")

  -- a visit confirms the built-in trainer and keeps one entry for them
  M.npcName = mallory
  M.trainer = { kind = "Tradeskills", skill = "Alchemy", services = { { name = "Elixir of Wisdom", cost = 450, rank = 90 } } }
  M.fireEvent("TRAINER_SHOW")
  M.advance(1)
  M.trainer, M.npcName = nil, nil
  text = hoverLines("Elixir of Wisdom")
  local _, mentions = text:gsub(mallory, "")
  equal(mentions, 1, "the visited trainer is listed once")
  check(text:find(L.CRAFT_CONFIRMED, 1, true), "the visited trainer is not marked as seen")
  M.click(tabs.which.chips[1])
  M.areas = {}
end)

----------------------------------------------------------------------------
-- 9. farming

test("farming: loot is valued and gold per hour is tracked by zone", function()
  Farm:Reset()
  ns.settings.farmAuto = true
  -- someone else's loot and crafted items do not count
  M.loot(M.itemLink(2589), 3, "Player-1-0099")
  check(Farm:Current() == nil, "another player's loot started a session")
  M.fireEvent("CHAT_MSG_LOOT", "You create: " .. M.itemLink(2862) .. ".", "Me", "", "", "Me", "", 0, 0, "", 0, 1, "Player-1-0001")
  check(Farm:Current() == nil, "a crafted item started a session")

  M.loot(M.itemLink(2589), 5)
  local session = Farm:Current()
  check(session and session.running, "the first loot did not start a session")
  equal(session.items[2589], 5, "looted linen")
  M.lootMoney(1234)
  equal(session.money, 1234, "looted gold")
  -- gold from elsewhere (not while looting) does not count
  M.advance(5)
  M.money = M.money + 5000
  M.fireEvent("PLAYER_MONEY")
  equal(session.money, 1234, "gold outside loot counted")
  M.advance(400)
  M.mapID = 1436
  M.loot(M.itemLink(2838), 2)
  M.advance(400)
  local summary = Farm:Summary()
  local linenValue = Farm.Value(2589)
  check(linenValue and linenValue > 13, "linen is worth more on the auction house than at a vendor")
  equal(summary.money, 1234, "summary gold")
  check(summary.worth >= linenValue * 5, "summary worth")
  check(summary.perHour and summary.perHour > 0, "gold per hour")
  check(math.abs(summary.active - 805) < 3, "active time " .. summary.active)
  ns.Main:Show("farm")
  M.advance(2)
  check(M.findText(frame, "Linen Cloth"), "farming page misses the linen")
  -- pause and resume
  M.click(ns.Main.pages.farm.ui.toggle)
  check(not Farm:Current().running, "pause")
  local paused = Farm:Active()
  M.advance(100)
  equal(math.floor(Farm:Active()), math.floor(paused), "time ran while paused")
  M.click(ns.Main.pages.farm.ui.toggle)
  check(Farm:Current().running, "resume")
  -- ending keeps it in the zone statistics
  M.click(ns.Main.pages.farm.ui.stop)
  check(Farm:Current() == nil, "session still running")
  local zones = Farm:Zones()
  equal(#zones, 2, "zones with enough time")
  check(M.findText(frame, "Elwynn Forest") and M.findText(frame, "Westfall"), "zones not shown")
  M.mapID = 1429
end)

test("an auto-started session pauses after ten idle minutes", function()
  Farm:Reset()
  M.loot(M.itemLink(2589), 1)
  M.advance(60)
  local before = Farm:Active()
  M.advance(Farm.IDLE_PAUSE + 60)
  local session = Farm:Current()
  check(not session.running, "the session kept running while idle")
  check(Farm:Active() < before + 60, "idle time was counted")
  Farm:Reset()
end)

----------------------------------------------------------------------------
-- 14. overpay guard

test("buying far above the usual price in Blizzard's window warns", function()
  local warnings = 0
  ns:Listen("ALERT", function(info) if info.kind == "guard" then warnings = warnings + 1 end end)
  local pricey = M.addAuction(4446, 1, 400 * G)
  AuctionHouseFrame:StartItemBuyout(pricey.id, pricey.buyout)
  equal(warnings, 1, "warning for a 10x item")
  equal(#M.blizzardBuys, 1, "Blizzard's own purchase flow still ran")
  local fair = M.addAuction(4446, 1, 41 * G)
  AuctionHouseFrame:StartItemBuyout(fair.id, fair.buyout)
  equal(warnings, 1, "warning for a fair price")
  AuctionHouseFrame:StartCommoditiesPurchase(2589, 5, 20 * G, 100 * G)
  equal(warnings, 2, "warning for an overpriced commodity")
  ns:Set("overpayWarn", false)
  AuctionHouseFrame:StartItemBuyout(pricey.id, pricey.buyout)
  equal(warnings, 2, "warning while switched off")
  ns:Set("overpayWarn", true)
  check(Guard.Check(500, 100, 200) == 5, "ratio")
  check(Guard.Check(150, 100, 200) == nil, "below the threshold")
  ns.Toast:HideAll()
end)

test("the new pages build, refresh and survive hovering", function()
  for _, id in ipairs({ "market", "craft", "mine", "farm", "settings", "deals" }) do
    ns.Main:Show(id)
    M.advance(2)
    check(ns.Main:IsShown(id), id .. " not shown")
    M.walk(frame, function(object)
      if object.scripts and object.scripts.OnEnter and object:IsVisible() then M.hover(object) end
    end)
  end
  -- every page is reachable from the sidebar
  equal(#ns.Main.order, 8, "pages")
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

test("no widget is anchored two ways on one axis", function()
  local problems = M.checkAllAnchors()
  equal(#problems, 0, "conflicting anchors: " .. table.concat(problems, "; "))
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
