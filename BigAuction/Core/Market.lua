-- BIG AUCTION - market movers: what rose and fell the most, from the daily
-- price history the scans collect.
--
-- Today's market value is compared with the median of the up to seven days
-- before it. Cheap items and thin markets are left out: their prices jump
-- around without meaning much.
local _, ns = ...

local Util, Stats, DB = ns.Util, ns.Stats, ns.DB
local Market = {}
ns.Market = Market

local abs = math.abs

Market.MIN_PRICE = 100 -- copper: below a silver, percentages are noise
Market.MIN_CHANGE = 10 -- percent
Market.MIN_LISTED = 3
Market.BASE_DAYS = 7

-- One record's movement, or nil when there is not enough history.
-- returns { now, before, change (percent), days (days compared) }
function Market.Movement(points)
  local count = #points
  if count < 2 then return nil end
  local last = points[count]
  if not last.mv or last.mv <= 0 then return nil end
  local base = {}
  for i = count - 1, 1, -1 do
    local point = points[i]
    if last.day - point.day > Market.BASE_DAYS then break end
    if point.mv and point.mv > 0 then base[#base + 1] = point.mv end
  end
  if #base == 0 then return nil end
  local before = Stats.Median(base)
  if not before or before <= 0 then return nil end
  return { now = last.mv, before = before, change = (last.mv - before) / before * 100, days = #base }
end

-- risers (sorted up, biggest first) and fallers (biggest drop first)
function Market:Movers(house)
  house = house or DB:Current()
  local up, down = {}, {}
  if not house then return up, down end
  local today = Util.DayOf(Util.Now())
  for key, rec in pairs(house.items) do
    -- only what is listed today and worth looking at
    if rec.d == today and (rec.q or 0) >= self.MIN_LISTED then
      local move = Market.Movement(DB:History(rec))
      if move and move.now >= self.MIN_PRICE and move.before >= self.MIN_PRICE and abs(move.change) >= self.MIN_CHANGE then
        move.key = key
        move.itemID = Util.ItemIDOfKey(key)
        move.q = rec.q
        move.perDay = ns.Velocity.PerDay(rec)
        if move.change > 0 then up[#up + 1] = move else down[#down + 1] = move end
      end
    end
  end
  table.sort(up, function(a, b) return a.change > b.change end)
  table.sort(down, function(a, b) return a.change < b.change end)
  return up, down
end
