-- BIG AUCTION - price statistics. Pure functions, no game API: unit tested.
--
-- A "lot" is { p = unit price in copper, q = units, ... }. A list of lots is a
-- snapshot of one item's auctions.
local _, ns = ...

local Stats = {}
ns.Stats = Stats

local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local sort = table.sort

local function byPrice(a, b)
  return a.p < b.p
end

function Stats.Sort(lots)
  sort(lots, byPrice)
  return lots
end

-- Merge lots of the same price into price levels (sorted ascending). Auctions
-- at one price have to be bought together or not at all: whatever is left
-- undercuts the buyer.
function Stats.Levels(lots)
  local levels, n = {}, 0
  for i = 1, #lots do
    local lot = lots[i]
    local top = levels[n]
    if top and top.p == lot.p then
      top.q = top.q + lot.q
    else
      n = n + 1
      levels[n] = { p = lot.p, q = lot.q }
    end
  end
  return levels
end

function Stats.TotalQuantity(lots)
  local total = 0
  for i = 1, #lots do total = total + lots[i].q end
  return total
end

-- Unit price at a fraction (0..1) of the quantity, walking up from the cheapest.
local function priceAtUnit(lots, unit)
  local seen = 0
  for i = 1, #lots do
    seen = seen + lots[i].q
    if seen >= unit then return lots[i].p end
  end
  return lots[#lots].p
end

-- Market value of an item from its current auctions (sorted ascending).
--
-- Looks at the cheap end of the market, where items actually sell: the
-- cheapest 30% of the units (at least 5 when there are that many), takes the
-- median of that window as the centre and averages what lies within +-30% of
-- it. Underpriced lots (the deals) and overpriced ones do not move the result.
function Stats.MarketValue(lots)
  local count = #lots
  if count == 0 then return nil end
  local total = Stats.TotalQuantity(lots)
  local window = min(total, max(ceil(total * 0.3), 5))
  local centre = priceAtUnit(lots, ceil(window / 2))
  local low, high = centre * 0.7, centre * 1.3
  local sum, units, seen = 0, 0, 0
  for i = 1, count do
    local lot = lots[i]
    local take = min(lot.q, window - seen)
    if take <= 0 then break end
    seen = seen + take
    if lot.p >= low and lot.p <= high then
      sum = sum + lot.p * take
      units = units + take
    end
  end
  if units == 0 then return centre end
  return floor(sum / units + 0.5)
end

function Stats.Median(values)
  local n = #values
  if n == 0 then return nil end
  local copy = {}
  for i = 1, n do copy[i] = values[i] end
  sort(copy)
  if n % 2 == 1 then return copy[(n + 1) / 2] end
  return floor((copy[n / 2] + copy[n / 2 + 1]) / 2 + 0.5)
end

-- Units priced within `tolerance` (0.3 = 30%) above the first lot from index
-- `from` on: how much supply backs the price we expect to sell at.
function Stats.Support(levels, from, tolerance)
  local first = levels[from]
  if not first then return 0 end
  local limit = first.p * (1 + tolerance)
  local units = 0
  for i = from, #levels do
    if levels[i].p > limit then break end
    units = units + levels[i].q
  end
  return units
end
