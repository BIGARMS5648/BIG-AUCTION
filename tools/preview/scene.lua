-- Plays a short session in the mock client and writes what the window shows
-- as draw lists (JSON), which render.py turns into PNG previews.
--
--   lua5.1 tools/preview/scene.lua <output dir> [koKR|enUS]
--
-- This is a mock-up rendered outside the game, not a screenshot: item icons
-- are placeholders and the item names and prices are made up.
local outDir = assert(arg[1], "usage: scene.lua <output dir> [locale]")
MOCK_ROOT = "tests"
local M = dofile("tests/wow_mock.lua")
M.locale = arg[2] or "koKR"
M.install()

local korean = M.locale == "koKR"
local G, S = 10000, 100
local DAY = 86400

local function name(ko, en) return korean and ko or en end

M.variantName = function(base) return name("원숭이의 " .. base, base .. " of the Monkey") end

-- id, name, quality, class, vendor price, commodity
local items = {
  { 2589, name("리넨 옷감", "Linen Cloth"), 1, 7, 13, true },
  { 2592, name("양모 옷감", "Wool Cloth"), 1, 7, 33, true },
  { 4306, name("비단 옷감", "Silk Cloth"), 1, 7, 150, true },
  { 2840, name("구리 주괴", "Copper Bar"), 1, 7, 10, true },
  { 3576, name("주석 주괴", "Tin Bar"), 1, 7, 35, true },
  { 2838, name("무거운 돌", "Heavy Stone"), 1, 7, 60 * S, true },
  { 3356, name("왕꽃잎풀", "Kingsblood"), 1, 7, 30, true },
  { 2453, name("찔레가시", "Bruiseweed"), 1, 7, 25, true },
  { 2318, name("가벼운 가죽", "Light Leather"), 1, 7, 15, true },
  { 10940, name("이상한 가루", "Strange Dust"), 1, 7, 0, true },
  { 929, name("치유 물약", "Healing Potion"), 1, 0, 75, true },
  { 15210, name("약탈자의 검", "Raider's Blade"), 2, 2, 42 * S, false },
  { 9801, name("정찰병의 망토", "Scout's Cloak"), 2, 4, 9 * S, false },
  { 12974, name("검은가시 곤봉", "Blackthorn Mace"), 3, 2, 1 * G + 20 * S, false },
  { 6660, name("달빛 반지", "Moonlight Band"), 3, 4, 60 * S, false },
  { 118, name("최하급 치유 물약", "Minor Healing Potion"), 1, 0, 5, true },
  { 2447, name("평온초", "Peacebloom"), 1, 7, 4, true },
  { 765, name("은엽수", "Silverleaf"), 1, 7, 4, true },
  { 3371, name("빈 약병", "Empty Vial"), 1, 7, 1, false },
  { 3372, name("납 약병", "Leaded Vial"), 1, 7, 10, false },
  { 3827, name("마나 물약", "Mana Potion"), 1, 0, 1 * S, true },
  { 3820, name("은빛 사향초", "Stranglekelp"), 1, 7, 15, true },
  { 2450, name("뱀뿌리", "Briarthorn"), 1, 7, 15, true },
  { 858, name("하급 치유 물약", "Lesser Healing Potion"), 1, 0, 25, true },
  { 3383, name("지혜의 비약", "Elixir of Wisdom"), 1, 0, 30, true },
  { 3389, name("방어의 비약", "Elixir of Defense"), 1, 0, 20, true },
  { 3824, name("암흑 오일", "Shadow Oil"), 1, 0, 60, true },
  { 6068, name("조제법: 암흑 오일", "Recipe: Shadow Oil"), 1, 9, 3 * S + 75, false },
}
for _, item in ipairs(items) do
  M.addItem(item[1], { name = item[2], quality = item[3], classID = item[4], sellPrice = item[5], commodity = item[6], itemLevel = 28 })
end

-- markets: { itemID, usual unit price, cheap lots { units, price }..., then the wall }
local markets = {
  { 2589, 18 * S, { 40, 6 * S } },
  { 2592, 42 * S, { 24, 19 * S }, { 10, 24 * S } },
  { 4306, 1 * G + 35 * S, { 12, 70 * S } },
  { 2840, 30 * S },
  { 3576, 85 * S, { 20, 38 * S } },
  { 2838, 2 * G + 10 * S, { 8, 35 * S } },
  { 3356, 95 * S },
  { 2453, 27 * S, { 30, 11 * S } },
  { 2318, 22 * S },
  { 10940, 64 * S, { 15, 30 * S } },
  { 929, 1 * G + 5 * S, { 10, 52 * S } },
  { 118, 30 * S },
  { 2447, 8 * S },
  { 765, 6 * S },
  { 3827, 1 * G + 80 * S },
  { 2450, 21 * S },
  { 858, 48 * S },
  { 3383, 1 * G + 20 * S },
  { 3389, 75 * S },
  { 3824, 1 * G + 10 * S },
}
for _, market in ipairs(markets) do
  local id, price = market[1], market[2]
  for i = 3, #market do M.addAuction(id, market[i][1], market[i][2]) end
  for i = 1, 14 do M.addAuction(id, 20, price + i * 3) end
end
M.addAuction(15210, 1, 6 * G + 50 * S)
for i = 1, 5 do M.addAuction(15210, 1, 28 * G + i * 37 * S) end
M.addAuction(9801, 1, 2 * G + 40 * S, { bonus = "12721" })
for i = 1, 4 do M.addAuction(9801, 1, 17 * G + i * 21 * S, { bonus = "12721" }) end
M.addAuction(6068, 1, 4 * G + 50 * S)
M.addAuction(12974, 1, 55 * G)
for i = 1, 4 do M.addAuction(12974, 1, 148 * G + i * G) end
for i = 1, 5 do M.addAuction(6660, 1, 44 * G + i * 55 * S) end

M.money = 1843 * G + 27 * S + 64

local ns = M.loadAddon("BigAuction", "BigAuction")
M.fireEvent("ADDON_LOADED", "BigAuction")
M.fireEvent("PLAYER_LOGIN")

-- nine days of price history, with a little movement
local house = ns.DB:House("Alliance", true)
local now = math.floor(M.serverTime)
local wobble = { 1.06, 0.97, 1.02, 0.94, 1.0, 1.05, 0.98, 1.03, 0.99 }
local function seed(key, price)
  for day = 9, 1, -1 do
    local value = math.floor(price * wobble[day])
    ns.DB:Observe(house, key, { ts = now - day * DAY, mv = value, mn = math.floor(value * 0.96), q = 200, n = 12 })
  end
end
-- a few items whose price moved this week
local moved = { [3576] = 0.7, [3356] = 0.74, [2450] = 0.8, [929] = 1.55, [2318] = 1.32, [858] = 1.21 }
for _, market in ipairs(markets) do seed(market[1], math.floor(market[2] * (moved[market[1]] or 1))) end
seed(15210, 29 * G)
seed("9801:12721", 17 * G + 50 * S)
seed(12974, 150 * G)
seed(6660, 46 * G)

----------------------------------------------------------------------------
-- dump

local frame

local function absolute(object)
  local l, b, w, h = M.rect(object)
  return l, b, w, h
end

local function pointOf(anchor)
  local l, b, w, h = M.rect(anchor.relativeTo)
  local hx, vy = M.H[anchor.point], M.V[anchor.point]
  local x = (hx == "l" and l) or (hx == "r" and l + w) or (l + w / 2)
  local y = (vy == "b" and b) or (vy == "t" and b + h) or (b + h / 2)
  return x + anchor.x, y + anchor.y
end

local function dump()
  local fl, fb, fw, fh = absolute(frame)
  local MARGIN = 28
  local ops = {}
  local function X(x) return x - fl + MARGIN end
  local function Y(top) return (fb + fh) - top + MARGIN end

  local function visit(object, clip, alpha)
    if not object.shown then return end
    alpha = alpha * (object.alpha or 1)
    if object.clips then
      local l, b, w, h = absolute(object)
      clip = { X(l), Y(b + h), w, h }
    end
    local regions = {}
    for _, region in ipairs(object.regions or {}) do
      if region.shown then regions[#regions + 1] = region end
    end
    table.sort(regions, function(a, b)
      if a.layer ~= b.layer then return a.layer < b.layer end
      if a.sublevel ~= b.sublevel then return a.sublevel < b.sublevel end
      return a.order < b.order
    end)
    for _, region in ipairs(regions) do
      local l, b, w, h = absolute(region)
      local a = alpha * (region.alpha or 1)
      if region.objectType == "Texture" and region.texture and w > 0 and h > 0 then
        local color = region.colorTexture or region.vertex or { 1, 1, 1, 1 }
        ops[#ops + 1] = {
          t = "tex", x = X(l), y = Y(b + h), w = w, h = h, file = region.texture, coords = region.coords,
          color = { color[1], color[2], color[3], (color[4] or 1) * a }, clip = clip,
        }
      elseif region.objectType == "FontString" and region.text and region.text ~= "" then
        local color = region.color or { 1, 1, 1, 1 }
        local constrained = region.width ~= nil
        if not constrained then
          local hasLeft, hasRight = false, false
          for _, p in ipairs(region.points) do
            if M.H[p.point] == "l" then hasLeft = true end
            if M.H[p.point] == "r" then hasRight = true end
          end
          constrained = hasLeft and hasRight
        end
        ops[#ops + 1] = {
          t = "text", x = X(l), y = Y(b + h), w = w, h = h, text = region.text, size = region.fontSize or 12,
          font = region.fontFile or "", color = { color[1], color[2], color[3], (color[4] or 1) * a },
          justify = region.justifyH or "LEFT", wrap = region.wrap or false, constrained = constrained, clip = clip,
        }
      elseif region.objectType == "Line" and region.from and region.to then
        local x1, y1 = pointOf(region.from)
        local x2, y2 = pointOf(region.to)
        local color = region.colorTexture or { 1, 1, 1, 1 }
        ops[#ops + 1] = {
          t = "line", x1 = X(x1), y1 = Y(y1), x2 = X(x2), y2 = Y(y2), thickness = region.thickness or 1,
          color = { color[1], color[2], color[3], (color[4] or 1) * a }, clip = clip,
        }
      end
    end
    if object.objectType == "EditBox" and object.text and object.text ~= "" then
      local l, b, w, h = absolute(object)
      local color = object.color or { 1, 1, 1, 1 }
      ops[#ops + 1] = {
        t = "text", x = X(l), y = Y(b + h), w = w, h = h, text = object.text, size = object.fontSize or 12,
        font = object.fontFile or "", color = { color[1], color[2], color[3], alpha },
        justify = object.justifyH or "LEFT", wrap = false, constrained = true, clip = clip,
      }
    end
    local children = {}
    for _, child in ipairs(object.children or {}) do children[#children + 1] = child end
    table.sort(children, function(a, b)
      local la, lb = a.level or 0, b.level or 0
      if la ~= lb then return la < lb end
      return a.order < b.order
    end)
    for _, child in ipairs(children) do visit(child, clip, alpha) end
  end
  visit(frame, nil, 1)
  local scene = { width = fw + MARGIN * 2, height = fh + MARGIN * 2, ops = ops }
  -- a tooltip on show is drawn below the row it belongs to
  local tip = GameTooltip
  if tip:IsShown() and tip.owner and tip.owner ~= frame then
    local l, b, w, h = absolute(tip.owner)
    local lines = {}
    for _, line in ipairs(tip.lines or {}) do
      lines[#lines + 1] = { left = line[1], right = line[2], color = line.color, rightColor = line.rightColor, wrap = line.wrap }
    end
    scene.tooltip = { x = X(l + math.min(220, w * 0.3)), y = Y(b) + 4, rowTop = Y(b + h), title = tip.text or "", lines = lines }
  end
  return scene
end

local function json(value)
  local kind = type(value)
  if kind == "table" then
    if #value > 0 or next(value) == nil then
      local parts = {}
      for i = 1, #value do parts[i] = json(value[i]) end
      return "[" .. table.concat(parts, ",") .. "]"
    end
    local parts = {}
    for key, inner in pairs(value) do parts[#parts + 1] = ("%q:%s"):format(key, json(inner)) end
    return "{" .. table.concat(parts, ",") .. "}"
  elseif kind == "string" then
    return '"' .. value:gsub("\\", "\\\\"):gsub('"', '\\"'):gsub("\n", "\\n") .. '"'
  elseif kind == "number" then
    return ("%.4f"):format(value)
  end
  return tostring(value)
end

local function save(file)
  M.advance(0.5)
  local handle = assert(io.open(outDir .. "/" .. file .. ".json", "w"))
  handle:write(json(dump()))
  handle:close()
  io.write("wrote ", file, ".json\n")
end

----------------------------------------------------------------------------
-- the session

M.openAuctionHouse()
M.advance(70)
frame = ns.Main.frame
assert(frame and frame:IsShown(), "the window did not open")

local list = ns.Main.pages.deals.ui.table
local function selectDeal(id)
  for index, deal in ipairs(list.data) do
    if deal.id == id then list:SetOffset(index - 3) end
  end
  for _, row in ipairs(list.rows) do
    if row:IsVisible() and row.item and row.item.id == id then
      M.click(row)
      M.advance(2)
      return row.item
    end
  end
  error("no row for " .. id)
end

selectDeal("flip:4306")
list:SetOffset(0)
save("deals")

-- buy a few things so the other pages have something to show
local buy = ns.Main.pages.deals.ui.detail.body.buy
for _, id in ipairs({ "flip:15210", "flip:2592", "vendor:2838", "flip:9801:12721" }) do
  local deal = selectDeal(id)
  M.click(buy)
  M.advance(1.5)
  if deal.commodity then
    M.click(buy)
    M.advance(1.5)
  end
  M.advance(6)
end

-- the mail was collected
M.bags[0][1] = { itemID = 15210, count = 1 }
M.bags[0][2] = { itemID = 2592, count = 20 }
M.bags[0][3] = { itemID = 2592, count = 4 }
M.bags[0][4] = { itemID = 9801, count = 1, bonus = "12721" }
M.fireEvent("BAG_UPDATE_DELAYED")
ns.Main:Show("resell")
M.advance(20)
save("resell")

-- sell one, vendor the stones, then look at the ledger
local row = M.findButton(frame, name("약탈자의 검", "Raider's Blade"))
local post
M.walk(row, function(object)
  if object.objectType == "Button" and object ~= row and object.scripts.OnClick then post = object end
end)
M.click(post)
M.advance(3)
for id, entry in pairs(ns.Ledger.Data().posted) do
  if entry.key == 15210 then M.sellOwned(id) end
end
M.fireEvent("OWNED_AUCTIONS_UPDATED")
M.bags[1][1] = { itemID = 2838, count = 8 }
MerchantFrame = CreateFrame("Frame", "MerchantFrame", UIParent)
M.merchantOpen = true
M.fireEvent("MERCHANT_SHOW")
ns.Sell:VendorAll()
M.advance(5)
ns.Main:Show("ledger")
M.advance(2)
save("ledger")

ns.Main:Show("settings")
M.advance(2)
save("settings")

-- market: what moved this week, and the watch list
M.fireEvent("MERCHANT_CLOSED")
ns.Main:Show("market")
M.advance(2)
save("market")
ns.Watch:Add(3356, 3356, 80 * S, M.itemLink(3356))
ns.Watch:Add(2838, 2838, 1 * G + 50 * S, M.itemLink(2838))
ns.Watch:Add(12974, 12974, 120 * G, M.itemLink(12974))
ns.Watch:Add(4306, 4306, 1 * G, M.itemLink(4306))
M.advance(1)
M.click(ns.Main.pages.market.ui.tabs.chips[3])
M.advance(2)
save("watch")

-- my auctions: one undercut, one cheapest
M.bags[0][5] = { itemID = 4306, count = 12 }
M.fireEvent("BAG_UPDATE_DELAYED")
ns.Main:Show("resell")
M.advance(15)
for _, label in ipairs({ name("양모 옷감", "Wool Cloth"), name("원숭이의 정찰병의 망토", "Scout's Cloak of the Monkey") }) do
  local resellRow = M.findButton(frame, label)
  local postButton
  M.walk(resellRow, function(object)
    if object.objectType == "Button" and object ~= resellRow and object.scripts.OnClick then postButton = object end
  end)
  M.click(postButton)
  M.advance(3)
end
for _, owned in ipairs(M.owned) do
  if owned.itemKey.itemID == 2592 and owned.status == 0 then M.addAuction(2592, 20, owned.buyoutAmount - 120) end
end
ns.Main:Show("mine")
M.advance(15)
save("mine")

-- crafting: an alchemist's recipes
M.profession = {
  name = name("연금술", "Alchemy"),
  recipes = {
    [2330] = { output = 118, reagents = { { 2447, 1 }, { 765, 1 }, { 3371, 1 } } },
    [2337] = { output = 858, reagents = { { 118, 2 }, { 2450, 1 } } },
    [3447] = { output = 929, reagents = { { 3356, 1 }, { 2453, 1 }, { 3372, 1 } } },
    [3452] = { output = 3827, reagents = { { 3356, 1 }, { 3820, 1 }, { 3372, 1 } } },
    [3171] = { name = name("지혜의 비약", "Elixir of Wisdom"), output = 3383, learned = false,
      reagents = { { 765, 2 }, { 2450, 2 }, { 3371, 1 } } },
    [3177] = { name = name("방어의 비약", "Elixir of Defense"), output = 3389, learned = false,
      reagents = { { 2450, 2 }, { 765, 1 }, { 3371, 1 } } },
    [3449] = { name = name("암흑 오일", "Shadow Oil"), output = 3824, learned = false,
      reagents = { { 765, 3 }, { 2450, 2 }, { 3372, 1 } } },
  },
}
-- zone names as the Korean client gives them (the English ones come with the data)
if korean then
  M.areas = {
    [12] = "엘윈 숲", [1519] = "스톰윈드", [1537] = "아이언포지", [38] = "모단 호수", [33] = "가시덤불 골짜기",
    [141] = "텔드랏실", [331] = "잿빛 골짜기", [15] = "먼지진흙 습지대", [357] = "페랄라스", [10] = "그늘숲",
    [400] = "버섯구름 봉우리",
  }
end
-- in Stormwind: the alchemy trainer there was visited once, the rest comes from the built-in data
M.maps[1453] = name("스톰윈드", "Stormwind City")
M.mapID = 1453
M.position = { 0.465, 0.797 }
M.npcName = name("릴리시아 나이트브리즈", "Lilyssia Nightbreeze")
M.trainer = {
  kind = "Tradeskills", skill = name("연금술", "Alchemy"),
  services = {
    { name = name("최하급 치유 물약", "Minor Healing Potion"), type = "used", cost = 10 },
    { name = name("방어의 비약", "Elixir of Defense"), type = "unavailable", cost = 1800, rank = 130 },
  },
}
M.fireEvent("TRAINER_SHOW")
M.advance(1)
M.trainer, M.npcName, M.position = nil, nil, nil
M.merchant = { { itemID = 3371, price = 4 }, { itemID = 3372, price = 40 } }
M.merchantOpen = true
M.fireEvent("MERCHANT_SHOW")
M.fireEvent("MERCHANT_CLOSED")
M.fireEvent("TRADE_SKILL_SHOW")
M.advance(1)
ns.Main:Show("craft")
M.advance(2)
save("craft")
M.click(ns.Main.pages.craft.ui.which.chips[2])
M.advance(1)
save("craft-unlearned")
-- the pointer rests on an unlearned recipe: who teaches it and where
local function hoverRecipe(label, file)
  local button = M.findButton(frame, label)
  assert(button, "no row for " .. label)
  M.enter(button)
  save(file)
  button:GetScript("OnLeave")(button)
end
hoverRecipe(name("방어의 비약", "Elixir of Defense"), "craft-where-trainer")
hoverRecipe(name("암흑 오일", "Shadow Oil"), "craft-where-vendor")
M.click(ns.Main.pages.craft.ui.which.chips[1])
M.mapID = 1429

-- farming: an hour in two zones
M.maps = { [1429] = name("엘윈 숲", "Elwynn Forest"), [1436] = name("서부 몰락지대", "Westfall") }
ns.Farm:Reset()
M.mapID = 1436
local drops = { { 2589, 4 }, { 2592, 2 }, { 2318, 3 }, { 765, 2 }, { 2447, 3 } }
for minute = 1, 40 do
  local drop = drops[minute % #drops + 1]
  M.loot(M.itemLink(drop[1]), drop[2])
  if minute % 3 == 0 then M.lootMoney(37 * S + minute * 11) end
  M.advance(60)
end
M.mapID = 1429
for minute = 1, 22 do
  local drop = drops[minute % 3 + 1]
  M.loot(M.itemLink(drop[1]), 1)
  if minute % 4 == 0 then M.lootMoney(12 * S) end
  M.advance(60)
end
ns.Main:Show("farm")
M.advance(2)
save("farm")

ns.Main:Show("deals")
M.advance(2)
if #M.errors > 0 then
  io.write("errors during the session:\n", table.concat(M.errors, "\n"), "\n")
  os.exit(1)
end
