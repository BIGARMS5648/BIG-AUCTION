-- BIG AUCTION - how fast items sell, estimated from consecutive full scans.
--
-- The full scan has no auction IDs, so auctions are told apart by their unit
-- price, stack size and time-left band. Between two scans of the same house:
--
--   vanished  auctions of a (price, stack) that are gone
--   expired   of those, as many as could have run out of time: an auction
--             whose band could end within the gap (counted as expired, never
--             as sold: the estimate stays on the low side)
--   reposted  a vanished auction that comes back cheaper with the same stack
--             size is an undercut repost, not a sale
--   partial   a commodity stack that shrank at the same price sold the
--             difference
--
-- What is left is sold. Sales and observed time decay with a one week half
-- life, so the rate follows the market.
local _, ns = ...

local Util = ns.Util
local Velocity = {}
ns.Velocity = Velocity

local floor, min = math.floor, math.min
local tonumber, pairs = tonumber, pairs
local sort, concat = table.sort, table.concat

Velocity.MIN_GAP = 10 * 60 -- closer scans see too little
Velocity.MAX_GAP = 3 * 3600 -- further apart, too much happens in between
Velocity.HALF_LIFE = 7 * 86400
Velocity.MIN_OBSERVED = 3600 -- seconds of observation before a rate is shown

-- shortest time left of each band (AuctionHouseTimeLeftBand 0..3), in seconds
local BAND_MIN = { [0] = 0, [1] = 1800, [2] = 7200, [3] = 43200 }

function Velocity.BandMin(band)
  local known = BAND_MIN[band]
  if known then return known end
  return 0
end

-- read the real band lengths from the client once
function Velocity.LoadBands()
  if not (C_AuctionHouse and C_AuctionHouse.GetTimeLeftBandInfo) then return end
  for band = 0, 3 do
    local ok, low = pcall(C_AuctionHouse.GetTimeLeftBandInfo, band)
    if ok and type(low) == "number" then BAND_MIN[band] = low end
  end
end

----------------------------------------------------------------------------
-- signatures: { ["price:stack:band"] = auctions }

function Velocity.Add(sig, price, stack, band)
  local id = price .. ":" .. stack .. ":" .. (band or 3)
  sig[id] = (sig[id] or 0) + 1
end

function Velocity.Encode(sig)
  local parts = {}
  for id, count in pairs(sig) do
    parts[#parts + 1] = count > 1 and (id .. "*" .. count) or id
  end
  sort(parts)
  return concat(parts, ",")
end

function Velocity.Decode(text)
  local sig = {}
  if not text or text == "" then return sig end
  for id, count in text:gmatch("([%d:]+)%*?(%d*)") do
    if id ~= "" then sig[id] = (sig[id] or 0) + (tonumber(count) or 1) end
  end
  return sig
end

-- group a signature by (price, stack): { ["price:stack"] = { total, bands = { [band] = n }, p, c } }
local function group(sig)
  local groups = {}
  for id, count in pairs(sig) do
    local p, c, b = id:match("^(%d+):(%d+):(%d+)$")
    if p then
      local gid = p .. ":" .. c
      local g = groups[gid]
      if not g then
        g = { total = 0, bands = {}, p = tonumber(p), c = tonumber(c) }
        groups[gid] = g
      end
      g.total = g.total + count
      b = tonumber(b)
      g.bands[b] = (g.bands[b] or 0) + count
    end
  end
  return groups
end

-- Units sold between two signatures of one item `gap` seconds apart.
function Velocity.Sold(previous, current, gap)
  local before, after = group(previous), group(current)
  local vanished, appeared = {}, {}

  for gid, g in pairs(before) do
    local now = after[gid]
    local gone = g.total - (now and now.total or 0)
    if gone > 0 then
      local couldExpire = 0
      for band, count in pairs(g.bands) do
        if Velocity.BandMin(band) < gap then couldExpire = couldExpire + count end
      end
      local left = gone - min(gone, couldExpire)
      if left > 0 then vanished[#vanished + 1] = { p = g.p, c = g.c, n = left } end
    end
  end
  for gid, g in pairs(after) do
    local was = before[gid]
    local new = g.total - (was and was.total or 0)
    if new > 0 then appeared[#appeared + 1] = { p = g.p, c = g.c, n = new } end
  end

  local sold = 0

  -- a stack that shrank at the same price: the difference sold
  for _, a in ipairs(appeared) do
    for _, v in ipairs(vanished) do
      if a.n > 0 and v.n > 0 and a.p == v.p and a.c < v.c then
        local matched = min(a.n, v.n)
        sold = sold + matched * (v.c - a.c)
        a.n, v.n = a.n - matched, v.n - matched
      end
    end
  end

  -- the same stack size back at a lower price: an undercut repost
  sort(vanished, function(x, y) return x.p > y.p end)
  for _, a in ipairs(appeared) do
    for _, v in ipairs(vanished) do
      if a.n > 0 and v.n > 0 and a.c == v.c and a.p < v.p then
        local matched = min(a.n, v.n)
        a.n, v.n = a.n - matched, v.n - matched
      end
    end
  end

  for _, v in ipairs(vanished) do sold = sold + v.n * v.c end
  return sold
end

----------------------------------------------------------------------------
-- rates

-- units sold per day, or nil while too little has been observed
function Velocity.PerDay(rec)
  if not rec or not rec.so or rec.so < Velocity.MIN_OBSERVED then return nil end
  return (rec.ss or 0) / rec.so * 86400
end

-- hours of observation behind a rate
function Velocity.Observed(rec)
  return rec and rec.so and floor(rec.so / 3600) or 0
end

local function account(rec, sold, gap)
  local decay = 0.5 ^ (gap / Velocity.HALF_LIFE)
  rec.ss = (rec.ss or 0) * decay + sold
  rec.so = (rec.so or 0) * decay + gap
  -- keep the saved numbers short
  rec.ss = floor(rec.ss * 100 + 0.5) / 100
  rec.so = floor(rec.so + 0.5)
end

-- Compare a new full scan with the previous one of the house, then keep the
-- new one for next time. sigs: { [price key] = signature }
function Velocity:Update(house, sigs, time)
  local previous = house.sig
  local gap = previous and (time - (previous.t or 0)) or 0
  local counted = 0
  if previous and gap >= self.MIN_GAP and gap <= self.MAX_GAP and type(previous.d) == "table" then
    local seen = {}
    for key, sig in pairs(sigs) do
      seen[key] = true
      local rec = house.items[key]
      -- a newcomer was not watched during the gap: nothing to learn yet
      local before = previous.d[key]
      if rec and before then
        account(rec, self.Sold(self.Decode(before), sig, gap), gap)
        counted = counted + 1
      end
      Util.Breathe()
    end
    -- listed before, gone now
    for key, text in pairs(previous.d) do
      if not seen[key] then
        local rec = house.items[key]
        if rec then account(rec, self.Sold(self.Decode(text), {}, gap), gap) end
      end
    end
  end
  local encoded = {}
  for key, sig in pairs(sigs) do encoded[key] = self.Encode(sig) end
  house.sig = { t = time, d = encoded }
  return counted, gap
end

-- A kept scan is only useful for the next few hours: do not carry it around.
function Velocity:Prune()
  local now = Util.Now()
  for _, house in pairs(ns.db.houses) do
    if type(house) == "table" and house.sig and now - (house.sig.t or 0) > self.MAX_GAP then
      house.sig = nil
    end
  end
end

ns:Listen("DB_READY", function() Velocity:Prune() end)
ns:Listen("LOGIN", function() Velocity.LoadBands() end)
