-- BIG AUCTION - price database.
--
-- BigAuctionDB.houses[houseKey].items[priceKey] = {
--   mv = market value of the last full scan (copper per unit)
--   mn = lowest unit buyout of the last scan
--   q  = units listed at the last scan, n = auctions (full scans only)
--   t  = time of the last sighting
--   d  = day the fields below belong to
--   ds, dc = sum and count of the day's market values, dn = the day's lowest price
--   h  = "day,mv,min;day,mv,min;..." one entry per earlier day, oldest first
--   il = item level of the auction house key (gear), needed to search for it
-- }
--
-- Every faction auction house of every realm / ruleset is its own market, so
-- each one gets its own table.
local _, ns = ...

local Util, Stats = ns.Util, ns.Stats
local DB = {}
ns.DB = DB

local floor, min = math.floor, math.min
local tonumber, tostring = tonumber, tostring

local RECENT_DAYS = 14 -- days of history the reference price looks at
local TREND_DAYS = 3 -- the most recent days, to notice falling prices

----------------------------------------------------------------------------
-- houses

local RULESETS = { "RP", "PvP", "Hardcore" }

local function ruleset()
  local active
  if C_GameRules and C_GameRules.IsGameRuleActive and Enum and Enum.GameRule then
    for _, name in ipairs(RULESETS) do
      local rule = Enum.GameRule[name .. "Ruleset"]
      if rule then
        local ok, on = pcall(C_GameRules.IsGameRuleActive, rule)
        if ok and on then active = (active and (active .. "-") or "") .. name:lower() end
      end
    end
  end
  return active
end

function DB:Realm()
  if self.realm then return self.realm end
  local region = GetCurrentRegionName and GetCurrentRegionName() or ""
  region = tostring(region or ""):lower():gsub("[^a-z]", "")
  if region == "" then region = "xx" end
  local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or (GetRealmName and GetRealmName()) or "realm"
  local rules = ruleset()
  self.realm = region .. "-" .. tostring(realm) .. (rules and ("-" .. rules) or "")
  return self.realm
end

-- faction: "Alliance", "Horde" or "Neutral"
function DB:HouseKey(faction)
  return self:Realm() .. " " .. faction
end

function DB:House(faction, create)
  local key = self:HouseKey(faction)
  local house = ns.db.houses[key]
  if not house and create then
    house = { items = {}, faction = faction }
    ns.db.houses[key] = house
  end
  return house
end

function DB:PlayerFaction()
  return UnitFactionGroup("player") or "Neutral"
end

-- The house prices are shown for: the open one, else the last one visited,
-- else the character's own faction.
function DB:CurrentFaction()
  local AH = ns.AH
  if AH and AH.open and AH.faction then return AH.faction end
  return ns.db.ui.lastFaction or self:PlayerFaction()
end

function DB:Current(create)
  return self:House(self:CurrentFaction(), create)
end

-- Share of the sale price the auction house keeps.
function DB:Cut(faction)
  faction = faction or self:CurrentFaction()
  return faction == "Neutral" and 0.15 or 0.05
end

----------------------------------------------------------------------------
-- history

local function parseHistory(text, out)
  if not text or text == "" then return out end
  for day, mv, mn in text:gmatch("(%d+),(%d+),(%d+)") do
    out[#out + 1] = { day = tonumber(day), mv = tonumber(mv), mn = tonumber(mn) }
  end
  return out
end

local function todayPoint(rec)
  if not rec.d then return nil end
  local mv = (rec.dc and rec.dc > 0) and floor(rec.ds / rec.dc + 0.5) or 0
  local mn = rec.dn or 0
  if mv == 0 and mn == 0 then return nil end
  return { day = rec.d, mv = mv, mn = mn }
end

-- close the record's current day and start `day`
local function roll(rec, day, keepDays)
  local point = todayPoint(rec)
  if point then
    -- %.0f, not %d: the client's %d is 32 bit and a price can exceed it
    local entry = ("%d,%.0f,%.0f"):format(point.day, point.mv, point.mn)
    local history = (rec.h and rec.h ~= "") and (rec.h .. ";" .. entry) or entry
    -- drop entries older than the retention window
    local oldest = day - keepDays
    local first = tonumber(history:match("^(%d+)"))
    while first and first < oldest do
      local rest = history:match("^[^;]*;(.*)$")
      if not rest then
        history = ""
        break
      end
      history = rest
      first = tonumber(history:match("^(%d+)"))
    end
    rec.h = history ~= "" and history or nil
  end
  rec.d, rec.ds, rec.dc, rec.dn = day, nil, nil, nil
end

-- All daily points of a record, oldest first, today included.
function DB:History(rec)
  local points = parseHistory(rec.h, {})
  local today = todayPoint(rec)
  if today then points[#points + 1] = today end
  return points
end

----------------------------------------------------------------------------
-- writing

-- obs: { ts = time, mv = market value?, mn = lowest price?, q = units?, n = auctions?, il = item level? }
function DB:Observe(house, key, obs)
  local items = house.items
  local rec = items[key]
  local day = Util.DayOf(obs.ts)
  if not rec then
    rec = { d = day }
    items[key] = rec
  elseif rec.d ~= day then
    roll(rec, day, ns.settings.historyDays)
  end
  if obs.mv then
    rec.mv = obs.mv
    rec.ds = (rec.ds or 0) + obs.mv
    rec.dc = (rec.dc or 0) + 1
    rec.n = obs.n
  end
  if obs.mn then
    rec.mn = obs.mn
    if not rec.dn or obs.mn < rec.dn then rec.dn = obs.mn end
  end
  if obs.q then rec.q = obs.q end
  if obs.il and obs.il > 0 then rec.il = obs.il end
  rec.t = obs.ts
  return rec
end

function DB:Get(key, house)
  house = house or self:Current()
  return house and house.items[key] or nil
end

----------------------------------------------------------------------------
-- reference price
--
-- What an item is worth here, judged from its history: the median of the
-- daily market values of the last two weeks, lowered to the median of the
-- last three days when prices are falling. Days with only a quick scan (no
-- market value) count with their lowest price once there are three of them.
--
-- returns price, days of data, "mv" | "min"

function DB:Reference(rec)
  if not rec then return nil, 0 end
  local points = self:History(rec)
  local count = #points
  if count == 0 then return nil, 0 end
  local newest = points[count].day
  local values, recent = {}, {}
  for i = 1, count do
    local point = points[i]
    if point.mv > 0 and newest - point.day < RECENT_DAYS then
      values[#values + 1] = point.mv
      if newest - point.day < TREND_DAYS then recent[#recent + 1] = point.mv end
    end
  end
  if #values > 0 then
    local price = Stats.Median(values)
    if #recent > 0 then price = min(price, Stats.Median(recent)) end
    return price, #values, "mv"
  end
  for i = 1, count do
    local point = points[i]
    if point.mn > 0 and newest - point.day < RECENT_DAYS then values[#values + 1] = point.mn end
  end
  if #values >= 3 then return Stats.Median(values), #values, "min" end
  return nil, #values
end

----------------------------------------------------------------------------
-- vendor prices (static item data, cached for good)

-- copper a vendor pays for one unit; nil when unknown yet or not sellable
function DB:VendorPrice(itemID)
  local cache = ns.db.vendor
  local known = cache[itemID]
  if known == nil then
    local name, _, _, sellPrice = Util.ItemInfo(itemID)
    if not name then return nil end
    known = sellPrice or 0
    cache[itemID] = known
  end
  if known > 0 then return known end
  return nil
end

-- Some items carry a sell price in their data yet no vendor takes them; their
-- tooltip then has no "Sell Price" line.
function DB:VendorAccepts(itemID)
  if not (C_TooltipInfo and C_TooltipInfo.GetItemByID and Enum and Enum.TooltipDataLineType) then return true end
  local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
  if not ok or type(data) ~= "table" or type(data.lines) ~= "table" then return true end
  local sellType = Enum.TooltipDataLineType.SellPrice
  for _, line in ipairs(data.lines) do
    if line.type == sellType then return true end
  end
  return false
end

----------------------------------------------------------------------------
-- housekeeping

-- Forget items that have not been listed for longer than the history window.
function DB:Prune()
  local cutoff = Util.Now() - ns.settings.historyDays * Util.DAY
  local removed = 0
  for houseKey, house in pairs(ns.db.houses) do
    if type(house) ~= "table" or type(house.items) ~= "table" then
      ns.db.houses[houseKey] = nil
    else
      -- no yielding inside the traversal: a scan may add keys in between
      for key, rec in pairs(house.items) do
        if (rec.t or 0) < cutoff then
          house.items[key] = nil
          removed = removed + 1
        end
      end
      if next(house.items) == nil and (house.lastFull or house.lastQuick or 0) < cutoff then
        ns.db.houses[houseKey] = nil
      end
    end
  end
  return removed
end

function DB:CountItems(house)
  house = house or self:Current()
  if not house then return 0 end
  local count = 0
  for _ in pairs(house.items) do count = count + 1 end
  return count
end

function DB:Wipe()
  ns.db.houses = {}
  ns:Fire("DB_WIPED")
end

ns:Listen("LOGIN", function()
  C_Timer.After(8, function() DB:Prune() end)
end)
